import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

import '../app_context.dart';
import '../core/db.dart';
import '../core/http.dart';
import '../core/rate_limit.dart';
import '../core/security.dart';
import '../core/validate.dart';
import '../services/email_service.dart';
import '../services/verification_codes.dart';

/// Thông tin tài khoản, cài đặt đồng bộ (UC10, UC13), sổ cái bằng chứng đồng ý (A4), mã thiết bị nhận thông báo
/// và các quyền của chủ thể dữ liệu: sửa thông tin (họ tên, email, số điện thoại), xuất bản sao dữ liệu, xóa tài khoản.
class AccountRoutes {
  final AppContext c;
  AccountRoutes(this.c);

  /// Nhập sai mật khẩu khi xác nhận thao tác nhạy cảm (đổi email, đổi SĐT, xóa tài khoản): tối đa 5 lần / 15 phút.
  final _pwConfirmFails = RateLimiter(5, const Duration(minutes: 15));
  final _emailCodeRequests = RateLimiter(5, const Duration(minutes: 15));
  final _exports = RateLimiter(5, const Duration(hours: 1));

  static const validPurposes = [
    'terms_and_privacy',
    'age_confirmation',
    'third_party_ai',
    'push_notifications',
  ];
  static const validSources = ['register', 'consent_gate', 'settings', 'ai_prompt'];

  Router get router => Router()
    ..get('/me', _me)
    ..patch('/me', _patchMe)
    ..get('/settings', _getSettings)
    ..patch('/settings', _patchSettings)
    ..get('/consents', _getConsents)
    ..post('/consents', _recordConsent)
    ..post('/devices', _registerDevice)
    ..delete('/devices', _removeDevice)
    ..post('/account/email/request', _emailChangeRequest)
    ..post('/account/email/confirm', _emailChangeConfirm)
    ..patch('/account/phone', _changePhone)
    ..get('/account/export', _export)
    ..post('/account/delete', _deleteAccount);

  /// Xác nhận lại bằng mật khẩu trước thao tác nhạy cảm. Sai quá 5 lần trong 15 phút thì tạm chặn.
  Future<Map<String, dynamic>> _confirmPassword(String userId, Object? password) async {
    if (_pwConfirmFails.count(userId) >= 5) {
      throw ApiError(429, 'rate_limited', 'Bạn đã nhập sai mật khẩu quá nhiều lần. Vui lòng thử lại sau 15 phút.');
    }
    final u = await c.db.one('SELECT id, email, phone, password_hash FROM users WHERE id = @u', {'u': userId});
    if (u == null) throw ApiError.unauthorized();
    if (password is! String || password.isEmpty || !await verifyPassword(password, u['password_hash'] as String)) {
      _pwConfirmFails.hit(userId);
      throw ApiError.badRequest('Mật khẩu không đúng', 'invalid_password');
    }
    return u;
  }


  Future<Map<String, dynamic>> _latestConsentsMap(String userId) async {
    final rows = await c.db.q(
      'SELECT DISTINCT ON (purpose) id, purpose, granted, recorded_at, legal_version, doc_sha256, app_version, locale, source '
      'FROM user_consents WHERE user_id = @u ORDER BY purpose, recorded_at DESC, id DESC',
      {'u': userId},
    );
    return {for (final r in rows) r['purpose'] as String: clean(r)};
  }

  Future<Response> _me(Request req) async {
    final u = await c.db.one(
        'SELECT id, full_name, email, phone, (pin_hash IS NOT NULL) AS has_pin, '
        'terms_accepted_at, terms_version, age_verified_at, min_age_confirmed, created_at '
        'FROM users WHERE id = @u',
        {'u': req.userId});
    if (u == null) throw ApiError.unauthorized();
    final consents = await _latestConsentsMap(req.userId);
    return jsonOk({
      ...clean(u),
      'consents': consents,
      // push: có cấu hình FCM và khóa đọc được (lỗi mạng tạm thời thì server tự thử lại, vẫn tính là bật).
      'features': {'ai': c.config.aiEnabled, 'push': c.push.enabled},
    });
  }

  /// Cho phép người dùng chỉnh sửa họ tên hồ sơ (quyền chỉnh sửa dữ liệu cá nhân - A4-f).
  Future<Response> _patchMe(Request req) async {
    final f = Fields(await readJson(req));
    final name = f.str('full_name', max: 100, label: 'Họ tên', noAngle: true);
    await c.db.exec('UPDATE users SET full_name = @n WHERE id = @u', {'n': name, 'u': req.userId});
    return _me(req);
  }

  /// Đổi email bước 1: xác nhận mật khẩu, gửi mã 6 số tới địa chỉ email MỚI (chứng minh người dùng sở hữu địa chỉ đó).
  Future<Response> _emailChangeRequest(Request req) async {
    final body = await readJson(req);
    final f = Fields(body);
    final newEmail = f.str('new_email', max: 255, label: 'Email mới').trim().toLowerCase();
    if (!emailRe.hasMatch(newEmail)) {
      throw ApiError.badRequest('Email không đúng định dạng', 'invalid_email');
    }
    final u = await _confirmPassword(req.userId, body['password']);
    if ((u['email'] as String?)?.toLowerCase() == newEmail) {
      throw ApiError.badRequest('Email mới trùng với email hiện tại', 'same_email');
    }
    final taken = await c.db.one('SELECT 1 FROM users WHERE lower(email) = @e', {'e': newEmail});
    if (taken != null) throw ApiError.conflict('Email đã được sử dụng', 'email_taken');
    if (!_emailCodeRequests.hit(req.userId)) {
      throw ApiError(429, 'rate_limited', 'Bạn đã yêu cầu gửi mã quá nhiều lần. Vui lòng thử lại sau 15 phút.');
    }
    final created = await c.db.tx((s) => VerificationCodes.create(
          s,
          userId: req.userId,
          purpose: VerificationCodes.emailChange,
          targetEmail: newEmail,
        ));
    final delivery = await c.email.sendEmailChangeCode(toEmail: newEmail, code: created.code);
    return jsonOk({
      'masked_email': EmailService.maskEmail(newEmail),
      'expires_in': 600,
      'delivery': delivery,
    });
  }

  /// Đổi email bước 2: nhập mã nhận ở email mới. Đúng mã thì cập nhật email và báo cho email cũ.
  Future<Response> _emailChangeConfirm(Request req) async {
    final body = await readJson(req);
    final code = (body['code'] is String ? body['code'] as String : '').trim();
    String? oldEmail;
    String? newEmail;
    final res = await c.db.tx<Object>((s) async {
      final r = await VerificationCodes.consume(
        s,
        userId: req.userId,
        purpose: VerificationCodes.emailChange,
        code: code,
      );
      if (r is ApiError) return r;
      newEmail = (r as Map)['target_email'] as String;
      final taken = await s.row(
        'SELECT 1 FROM users WHERE lower(email) = @e AND id <> @u',
        {'e': newEmail, 'u': req.userId},
      );
      // Ném lỗi để hoàn tác cả giao dịch: mã chưa bị tiêu, người dùng nhập email khác rồi xin mã mới.
      if (taken != null) throw ApiError.conflict('Email đã được sử dụng', 'email_taken');
      final old = await s.row('SELECT email FROM users WHERE id = @u FOR UPDATE', {'u': req.userId});
      oldEmail = old?['email'] as String?;
      await s.run('UPDATE users SET email = @e WHERE id = @u', {'e': newEmail, 'u': req.userId});
      return true;
    });
    if (res is ApiError) throw res;
    if (oldEmail != null && oldEmail != newEmail) {
      await c.email.sendNotice(
        toEmail: oldEmail!,
        subject: 'Email tài khoản đã được thay đổi',
        text: 'Email đăng nhập tài khoản SmartSpend của bạn vừa được đổi sang ${EmailService.maskEmail(newEmail!)}. '
            'Nếu không phải bạn, hãy liên hệ nhóm phát triển ngay.',
      );
    }
    return _me(req);
  }

  /// Đổi số điện thoại (xác nhận bằng mật khẩu). Hệ thống chưa gửi SMS nên chỉ kiểm tra định dạng và không trùng.
  Future<Response> _changePhone(Request req) async {
    final body = await readJson(req);
    final rawPhone = body['phone'] is String ? (body['phone'] as String).trim() : '';
    final phone = normalizeVnPhone(rawPhone);
    if (phone == null) {
      throw ApiError.badRequest(
        'Số điện thoại di động Việt Nam không hợp lệ (10 số bắt đầu bằng 03, 05, 07, 08, 09 hoặc +84)',
        'invalid_phone',
      );
    }
    final u = await _confirmPassword(req.userId, body['password']);
    if (u['phone'] == phone) {
      throw ApiError.badRequest('Số điện thoại mới trùng với số hiện tại', 'same_phone');
    }
    final taken = await c.db.one('SELECT 1 FROM users WHERE phone = @p AND id <> @u', {'p': phone, 'u': req.userId});
    if (taken != null) throw ApiError.conflict('Số điện thoại đã được sử dụng', 'phone_taken');
    try {
      await c.db.exec('UPDATE users SET phone = @p WHERE id = @u', {'p': phone, 'u': req.userId});
    } on ServerException catch (e) {
      if (e.code == '23505') throw ApiError.conflict('Số điện thoại đã được sử dụng', 'phone_taken');
      rethrow;
    }
    return _me(req);
  }

  /// Quyền được cung cấp dữ liệu: trả toàn bộ dữ liệu của người dùng dưới dạng JSON
  /// (không gồm mật khẩu, mã PIN, mã xác minh, token; ảnh giao dịch chỉ có thông tin, không kèm tệp).
  Future<Response> _export(Request req) async {
    if (!_exports.hit(req.userId)) {
      throw ApiError(429, 'rate_limited', 'Bạn đã xuất dữ liệu quá nhiều lần, vui lòng thử lại sau 1 giờ.');
    }
    final u = req.userId;
    Future<List<Map<String, dynamic>>> rows(String sql) async => (await c.db.q(sql, {'u': u})).map(clean).toList();

    final profile = await c.db.one(
      'SELECT id, full_name, email, phone, terms_accepted_at, terms_version, age_verified_at, '
      'min_age_confirmed, created_at, updated_at FROM users WHERE id = @u',
      {'u': u},
    );
    if (profile == null) throw ApiError.unauthorized();
    final data = {
      'format': 'smartspend-export',
      'format_version': 1,
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'profile': clean(profile),
      'settings': (await rows(
              'SELECT budget_alerts_enabled, smart_alerts_enabled, ai_third_party_enabled, push_notifications_enabled, '
              'timezone, updated_at FROM user_settings WHERE user_id = @u'))
          .firstOrNull,
      'consents':
          await rows('SELECT purpose, granted, recorded_at, legal_version, doc_sha256, app_version, locale, source '
              'FROM user_consents WHERE user_id = @u ORDER BY recorded_at'),
      'wallets': await rows(
          'SELECT id, name, type, currency, balance, note, include_in_total, is_archived, created_at, updated_at '
          'FROM wallets WHERE user_id = @u ORDER BY created_at'),
      'currency_rates': await rows(
          'SELECT currency, rate_hundredths, updated_at FROM currency_rates WHERE user_id = @u ORDER BY currency'),
      'categories': await rows('SELECT id, name, type, icon, color, is_default, is_hidden, created_at, updated_at '
          'FROM categories WHERE user_id = @u ORDER BY type, name'),
      'transactions': await rows(
          'SELECT id, wallet_id, to_wallet_id, category_id, type, amount, to_amount, occurred_at, note, source, '
          'created_at, updated_at, deleted_at FROM transactions WHERE user_id = @u ORDER BY occurred_at'),
      'attachments': await rows('SELECT id, transaction_id, mime_type, size_bytes, width, height, created_at '
          'FROM transaction_attachments WHERE user_id = @u ORDER BY created_at'),
      'budgets': await rows('SELECT b.id, b.name, b.amount_limit, b.period, b.scope, b.created_at, b.updated_at, '
          'COALESCE((SELECT array_agg(bc.category_id::text) FROM budget_categories bc WHERE bc.budget_id = b.id), '
          "'{}') AS category_ids FROM budgets b WHERE b.user_id = @u ORDER BY b.created_at"),
      'alerts': await rows(
          'SELECT id, type, title, body, feedback, sent_at, read_at FROM alerts WHERE user_id = @u ORDER BY sent_at'),
      'ai_insights': await rows(
          'SELECT id, period_start, period_end, kind, title, content, action, status, trigger_type, created_at '
          'FROM ai_insights WHERE user_id = @u ORDER BY created_at'),
      'sessions':
          await rows('SELECT device_name, created_at, expires_at, revoked_at FROM refresh_tokens WHERE user_id = @u '
              'ORDER BY created_at DESC LIMIT 100'),
      'activity_log':
          await rows('SELECT entity, entity_id, action, changed_fields, created_at FROM audit_logs WHERE user_id = @u '
              'ORDER BY created_at DESC LIMIT 1000'),
    };
    final name = 'smartspend-du-lieu-${DateTime.now().toUtc().toIso8601String().substring(0, 10)}.json';
    return Response.ok(
      const JsonEncoder.withIndent('  ').convert(data),
      headers: {
        'content-type': 'application/json; charset=utf-8',
        'content-disposition': 'attachment; filename="$name"',
        'cache-control': 'no-store',
      },
    );
  }

  /// Quyền xóa dữ liệu: xác nhận mật khẩu rồi xóa tài khoản và toàn bộ dữ liệu (các bảng xóa theo khóa ngoại
  /// ON DELETE CASCADE), sau đó xóa tệp ảnh giao dịch trong kho lưu trữ. Không hoàn tác được.
  Future<Response> _deleteAccount(Request req) async {
    final body = await readJson(req);
    final u = await _confirmPassword(req.userId, body['password']);
    final keys = (await c.db.q(
      'SELECT storage_key FROM transaction_attachments WHERE user_id = @u',
      {'u': req.userId},
    ))
        .map((r) => r['storage_key'] as String)
        .toList();
    await c.db.exec('DELETE FROM users WHERE id = @u', {'u': req.userId});
    for (final k in keys) {
      try {
        await c.storage.delete(k);
      } catch (e) {
        stderr.writeln('[account] Không xóa được tệp ảnh khi xóa tài khoản (${e.runtimeType})');
      }
    }
    final email = u['email'] as String?;
    if (email != null) {
      await c.email.sendNotice(
        toEmail: email,
        subject: 'Tài khoản đã được xóa',
        text: 'Tài khoản SmartSpend gắn với địa chỉ email này và toàn bộ dữ liệu đã được xóa theo yêu cầu của bạn.',
      );
    }
    return noContent();
  }

  Future<Response> _getSettings(Request req) async {
    final s = await c.db.one(
        'SELECT budget_alerts_enabled, smart_alerts_enabled, ai_third_party_enabled, '
        'push_notifications_enabled, timezone FROM user_settings WHERE user_id = @u',
        {'u': req.userId});
    return jsonOk(s);
  }

  Future<Response> _patchSettings(Request req) async {
    final f = Fields(await readJson(req));
    final sets = <String>[];
    final p = <String, dynamic>{'u': req.userId};
    if (f.has('budget_alerts_enabled')) {
      sets.add('budget_alerts_enabled = @b');
      p['b'] = f.boolean('budget_alerts_enabled');
    }
    if (f.has('smart_alerts_enabled')) {
      sets.add('smart_alerts_enabled = @s');
      p['s'] = f.boolean('smart_alerts_enabled');
    }
    if (f.has('timezone')) {
      final tz = f.str('timezone', max: 50);
      final ok = await c.db.one('SELECT 1 FROM pg_timezone_names WHERE name = @t', {'t': tz});
      if (ok == null) throw ApiError.badRequest('Múi giờ không hợp lệ');
      sets.add('timezone = @tz');
      p['tz'] = tz;
    }
    if (sets.isNotEmpty) {
      await c.db.exec('UPDATE user_settings SET ${sets.join(', ')} WHERE user_id = @u', p);
    }
    return _getSettings(req);
  }

  Future<Response> _getConsents(Request req) async {
    final active = await _latestConsentsMap(req.userId);
    final history = await c.db.q(
      'SELECT id, purpose, granted, recorded_at, legal_version, doc_sha256, app_version, locale, source '
      'FROM user_consents WHERE user_id = @u ORDER BY recorded_at DESC LIMIT 50',
      {'u': req.userId},
    );
    return jsonOk({
      'active': active,
      'items': history.map(clean).toList(),
    });
  }

  /// Ghi bản ghi đồng ý hoặc rút lại đồng ý chỉ-thêm (append-only, A4-d).
  /// Hỗ trợ gửi đơn mục đích `{purpose, granted, ...}` hoặc danh sách `{purposes: [...], granted, ...}`.
  Future<Response> _recordConsent(Request req) async {
    final f = Fields(await readJson(req));
    final rawPurposes = f.body['purposes'];
    final purposes = <String>[];
    if (rawPurposes is List) {
      for (final p in rawPurposes) {
        if (p is! String || !validPurposes.contains(p)) {
          throw ApiError.badRequest('Mục đích đồng ý không hợp lệ', 'invalid_purpose');
        }
        if (!purposes.contains(p)) purposes.add(p);
      }
    } else {
      purposes.add(f.oneOf('purpose', validPurposes, label: 'Mục đích đồng ý'));
    }
    if (purposes.isEmpty) throw ApiError.badRequest('Thiếu mục đích đồng ý', 'invalid_purpose');

    final granted = f.boolean('granted');
    final legalVersion = f.str('legal_version', max: 32, label: 'Phiên bản pháp lý');
    final docSha256 = f.str('doc_sha256', max: 128, label: 'Mã băm văn bản');
    final appVersion = (f.optStr('app_version', max: 32) ?? '1.0.0+1').trim();
    final locale = (f.optStr('locale', max: 16) ?? 'vi').trim();
    final source = f.oneOf('source', validSources, label: 'Nguồn ghi nhận');
    final minAge = (f.body['min_age'] is int ? f.body['min_age'] as int : 16).clamp(13, 100);

    final inserted = await c.db.tx((s) async {
      final out = <Map<String, dynamic>>[];
      for (final purpose in purposes) {
        final r = await s.row(
          'INSERT INTO user_consents (user_id, purpose, granted, legal_version, doc_sha256, app_version, locale, source) '
          'VALUES (@u, @p, @g, @lv, @sha, @av, @loc, @src) '
          'RETURNING id, purpose, granted, recorded_at, legal_version, doc_sha256, app_version, locale, source',
          {
            'u': req.userId,
            'p': purpose,
            'g': granted,
            'lv': legalVersion,
            'sha': docSha256,
            'av': appVersion.isEmpty ? '1.0.0+1' : appVersion,
            'loc': locale.isEmpty ? 'vi' : locale,
            'src': source,
          },
        );
        out.add(clean(r!));

        if (purpose == 'terms_and_privacy' && granted) {
          await s.run(
            'UPDATE users SET terms_accepted_at = now(), terms_version = @lv WHERE id = @u',
            {'lv': legalVersion, 'u': req.userId},
          );
        } else if (purpose == 'age_confirmation' && granted) {
          await s.run(
            'UPDATE users SET age_verified_at = now(), min_age_confirmed = @age WHERE id = @u',
            {'age': minAge, 'u': req.userId},
          );
        } else if (purpose == 'third_party_ai') {
          await s.run(
            'UPDATE user_settings SET ai_third_party_enabled = @g WHERE user_id = @u',
            {'g': granted, 'u': req.userId},
          );
        } else if (purpose == 'push_notifications') {
          await s.run(
            'UPDATE user_settings SET push_notifications_enabled = @g WHERE user_id = @u',
            {'g': granted, 'u': req.userId},
          );
          if (!granted) {
            await s.run('DELETE FROM device_tokens WHERE user_id = @u', {'u': req.userId});
          }
        }
      }
      return out;
    });

    final active = await _latestConsentsMap(req.userId);
    return jsonOk({'recorded': inserted, 'active': active}, status: 201);
  }

  Future<Response> _registerDevice(Request req) async {
    final st = await c.db.one(
      'SELECT push_notifications_enabled FROM user_settings WHERE user_id = @u',
      {'u': req.userId},
    );
    if (st?['push_notifications_enabled'] != true) {
      throw ApiError(
        403,
        'push_consent_required',
        'Thông báo đẩy đang tắt trong mục Quyền riêng tư và dữ liệu.',
      );
    }
    final f = Fields(await readJson(req));
    final token = f.str('push_token', min: 10, max: 4096);
    final platform = f.oneOf('platform', ['android', 'ios']);
    // Mã thiết bị gắn với tài khoản đang đăng nhập; nếu máy đổi tài khoản thì chuyển chủ.
    await c.db.exec(
        'INSERT INTO device_tokens (user_id, push_token, platform) VALUES (@u, @t, @p) '
        'ON CONFLICT (push_token) DO UPDATE SET user_id = EXCLUDED.user_id, platform = EXCLUDED.platform, '
        'last_seen_at = now()',
        {'u': req.userId, 't': token, 'p': platform});
    return noContent();
  }

  Future<Response> _removeDevice(Request req) async {
    final f = Fields(await readJson(req));
    final token = f.str('push_token', min: 10, max: 4096);
    await c.db.exec('DELETE FROM device_tokens WHERE user_id = @u AND push_token = @t',
        {'u': req.userId, 't': token});
    return noContent();
  }
}
