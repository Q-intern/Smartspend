import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

import '../app_context.dart';
import '../core/db.dart';
import '../core/http.dart';
import '../core/validate.dart';

/// Thông tin tài khoản, cài đặt đồng bộ (UC10, UC13), sổ cái bằng chứng đồng ý (A4) và mã thiết bị nhận thông báo.
class AccountRoutes {
  final AppContext c;
  AccountRoutes(this.c);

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
    ..delete('/devices', _removeDevice);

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
