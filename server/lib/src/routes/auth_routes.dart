import 'package:postgres/postgres.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:uuid/uuid.dart';

import '../app_context.dart';
import '../core/db.dart';
import '../core/http.dart';
import '../core/rate_limit.dart';
import '../core/security.dart';
import '../core/validate.dart';
import '../services/email_service.dart';
import '../services/verification_codes.dart';

/// UC01 Đăng ký, UC02 Đăng nhập 2 bước (Mật khẩu -> Mã PIN bắt buộc),
/// chống dò PIN lũy tiến bền vững (B4) và đặt lại PIN qua xác minh Email (B5).
class AuthRoutes {
  final AppContext c;
  AuthRoutes(this.c)
      : _registerByIp = RateLimiter(c.config.registerPerHour, const Duration(hours: 1)),
        _loginByIp = RateLimiter(c.config.loginPer15Min, const Duration(minutes: 15));

  final RateLimiter _registerByIp;
  final RateLimiter _loginByIp;
  // Đếm sai cho định danh không tồn tại, để phản hồi giống hệt tài khoản có thật.
  final _unknownIdFails = RateLimiter(5, const Duration(minutes: 15));
  final _forgotByUser = RateLimiter(5, const Duration(minutes: 15));
  // Quên mật khẩu: tối đa 5 lần xin mã mỗi tài khoản và 20 lần mỗi IP trong 15 phút.
  final _pwForgotById = RateLimiter(5, const Duration(minutes: 15));
  final _pwForgotByIp = RateLimiter(20, const Duration(minutes: 15));
  // Đổi mật khẩu: nhập sai mật khẩu hiện tại quá 5 lần trong 15 phút thì tạm chặn.
  final _pwChangeFails = RateLimiter(5, const Duration(minutes: 15));

  static const _genericLoginError = 'Email hoặc mật khẩu không đúng';
  static const _lockedMessage = 'Bạn đã nhập sai quá nhiều lần. Vui lòng thử lại sau 15 phút.';

  Router get router => Router()
    ..post('/register', _register)
    ..post('/login', _login)
    ..post('/refresh', _refresh)
    ..post('/logout', _logout)
    ..post('/pin/setup', _pinSetup)
    ..post('/pin/verify', _pinVerify)
    ..post('/pin/change', _pinChange)
    ..post('/pin/forgot/request', _pinForgotRequest)
    ..post('/pin/forgot/verify', _pinForgotVerify)
    ..post('/pin/forgot/confirm', _pinForgotConfirm)
    ..post('/password/forgot/request', _passwordForgotRequest)
    ..post('/password/forgot/confirm', _passwordForgotConfirm)
    ..post('/password/change', _passwordChange);

  Map<String, dynamic> _publicUser(Map<String, dynamic> u) => clean({
        'id': u['id'],
        'full_name': u['full_name'],
        'email': u['email'],
        'phone': u['phone'],
        'has_pin': u['has_pin'] == true || u['pin_hash'] != null,
        'terms_accepted_at': u['terms_accepted_at'],
        'terms_version': u['terms_version'],
        'age_verified_at': u['age_verified_at'],
        'min_age_confirmed': u['min_age_confirmed'],
        if (u.containsKey('created_at')) 'created_at': u['created_at'],
      });

  Future<Response> _register(Request req) async {
    if (!_registerByIp.hit(req.clientIp)) {
      throw ApiError(429, 'rate_limited', 'Bạn đã đăng ký quá nhiều lần, vui lòng thử lại sau');
    }
    final f = Fields(await readJson(req));
    final name = f.str('full_name', max: 100, label: 'Họ tên', noAngle: true);
    final email = f.str('email', max: 255, label: 'Email').trim().toLowerCase();
    if (!emailRe.hasMatch(email)) {
      throw ApiError.badRequest('Email không đúng định dạng', 'invalid_email');
    }

    final rawPhone = f.body['phone'] is String ? (f.body['phone'] as String).trim() : '';
    final phone = normalizeVnPhone(rawPhone);
    if (phone == null) {
      throw ApiError.badRequest(
        'Số điện thoại di động Việt Nam không hợp lệ (10 số bắt đầu bằng 03, 05, 07, 08, 09 hoặc +84)',
        'invalid_phone',
      );
    }

    final termsAccepted = f.body['terms_accepted'] == true;
    if (!termsAccepted) {
      throw ApiError.badRequest('Bạn cần đồng ý để tiếp tục', 'terms_required');
    }

    // Xác nhận đủ tuổi tối thiểu (A4-b): bắt buộc gửi age_confirmed = true, thiếu trường cũng bị từ chối.
    if (f.body['age_confirmed'] != true) {
      throw ApiError.badRequest('Bạn cần xác nhận đủ độ tuổi tối thiểu để tiếp tục', 'age_required');
    }
    final minAgeRaw = f.body['min_age'];
    final minAge = (minAgeRaw is int ? minAgeRaw : 16).clamp(13, 100);

    final termsVersion = (f.optStr('terms_version', max: 32) ?? '2026-11-30').trim();
    final docSha256 = (f.optStr('doc_sha256', max: 128) ?? 'sha256_pending').trim();
    final appVersion = (f.optStr('app_version', max: 32) ?? '1.0.0+1').trim();
    final locale = (f.optStr('locale', max: 16) ?? 'vi').trim();

    final pw = f.body['password'];
    if (pw is! String) throw ApiError.badRequest('Mật khẩu không hợp lệ');
    final prob = passwordProblem(pw);
    if (prob != null) throw ApiError.badRequest(prob, 'weak_password');
    final device = f.optStr('device_name', max: 100);

    final dupEmail = await c.db.one('SELECT 1 FROM users WHERE lower(email) = @e', {'e': email});
    if (dupEmail != null) {
      throw ApiError.conflict('Email đã được sử dụng', 'email_taken');
    }
    final dupPhone = await c.db.one('SELECT 1 FROM users WHERE phone = @p', {'p': phone});
    if (dupPhone != null) {
      throw ApiError.conflict('Số điện thoại đã được sử dụng', 'phone_taken');
    }

    final hash = await hashPassword(pw);
    try {
      final result = await c.db.tx((s) async {
        final u = await s.row(
          'INSERT INTO users (full_name, email, phone, password_hash, terms_accepted_at, terms_version, age_verified_at, min_age_confirmed) '
          'VALUES (@n, @e, @p, @h, now(), @tv, now(), @age) '
          'RETURNING id, full_name, email, phone, (pin_hash IS NOT NULL) AS has_pin, '
          'terms_accepted_at, terms_version, age_verified_at, min_age_confirmed, created_at',
          {
            'n': name,
            'e': email,
            'p': phone,
            'h': hash,
            'tv': termsVersion.isEmpty ? '2026-11-30' : termsVersion,
            'age': minAge,
          },
        );
        final uid = u!['id'] as String;
        await s.run('SELECT init_user_data(@id)', {'id': uid});

        // Bằng chứng đồng ý chỉ-thêm (A4-d): ghi khi đăng ký thành công, không lưu IP.
        for (final purpose in const ['terms_and_privacy', 'age_confirmation']) {
          await s.run(
            'INSERT INTO user_consents (user_id, purpose, granted, legal_version, doc_sha256, app_version, locale, source) '
            'VALUES (@u, @p, TRUE, @lv, @sha, @av, @loc, \'register\')',
            {
              'u': uid,
              'p': purpose,
              'lv': termsVersion.isEmpty ? '2026-11-30' : termsVersion,
              'sha': docSha256.isEmpty ? 'sha256_pending' : docSha256,
              'av': appVersion.isEmpty ? '1.0.0+1' : appVersion,
              'loc': locale.isEmpty ? 'vi' : locale,
            },
          );
        }

        // B1.1 & B2: Chưa cấp access_token/refresh_token ở bước đăng ký — bắt buộc tạo mã PIN trước.
        final pinTicket = c.jwt.issuePinTicket(uid, mode: 'setup', deviceName: device);
        return {
          'status': 'pin_setup_required',
          'pin_status': 'setup_required',
          'pin_ticket': pinTicket,
          'pin_ticket_expires_in': 300,
          'user': _publicUser(u),
        };
      });
      return jsonOk(result, status: 201);
    } on ServerException catch (e) {
      if (e.code == '23505') {
        final constraint = e.constraintName ?? '';
        if (constraint.contains('phone')) {
          throw ApiError.conflict('Số điện thoại đã được sử dụng', 'phone_taken');
        }
        throw ApiError.conflict('Email đã được sử dụng', 'email_taken');
      }
      rethrow;
    }
  }

  Future<Response> _login(Request req) async {
    if (!_loginByIp.hit(req.clientIp)) {
      throw ApiError(429, 'rate_limited', 'Bạn thao tác quá nhanh, vui lòng thử lại sau');
    }
    final f = Fields(await readJson(req));
    final rawId = (f.body['identifier'] is String
            ? f.body['identifier'] as String
            : (f.body['email'] is String ? f.body['email'] as String : ''))
        .trim();
    final pw = f.body['password'] is String ? f.body['password'] as String : '';
    final device = f.optStr('device_name', max: 100);
    if (rawId.isEmpty || pw.isEmpty || rawId.length > 255 || pw.length > 200) {
      throw ApiError(401, 'invalid_credentials', _genericLoginError);
    }

    final isEmail = rawId.contains('@');
    final normEmail = isEmail ? rawId.toLowerCase() : null;
    final normPhone = isEmail ? null : normalizeVnPhone(rawId);
    final rateKey = normEmail ?? normPhone ?? rawId.toLowerCase();

    const cols =
        'id, full_name, email, phone, password_hash, (pin_hash IS NOT NULL) AS has_pin, '
        'pin_failed_count, pin_reset_required, '
        'GREATEST(0, CEIL(EXTRACT(EPOCH FROM (pin_locked_until - now()))))::int AS pin_lock_sec, '
        'terms_accepted_at, terms_version, age_verified_at, min_age_confirmed, '
        'failed_login_count, (locked_until IS NOT NULL AND locked_until > now()) AS locked';

    Map<String, dynamic>? u;
    if (normEmail != null) {
      u = await c.db.one('SELECT $cols FROM users WHERE lower(email) = @e', {'e': normEmail});
    } else if (normPhone != null) {
      u = await c.db.one('SELECT $cols FROM users WHERE phone = @p', {'p': normPhone});
    }

    if (u == null) {
      await verifyPassword(pw, await dummyHash);
      if (_unknownIdFails.count(rateKey) >= 5) {
        throw ApiError(429, 'login_locked', _lockedMessage);
      }
      _unknownIdFails.hit(rateKey);
      if (_unknownIdFails.count(rateKey) >= 5) {
        throw ApiError(429, 'login_locked', _lockedMessage);
      }
      throw ApiError(401, 'invalid_credentials', _genericLoginError);
    }
    final user = u;
    if (user['locked'] == true) throw ApiError(429, 'login_locked', _lockedMessage);

    final ok = await verifyPassword(pw, user['password_hash'] as String);
    if (!ok) {
      final r = await c.db.one(
        'UPDATE users SET '
        'failed_login_count = CASE WHEN failed_login_count + 1 >= 5 THEN 0 ELSE failed_login_count + 1 END, '
        "locked_until = CASE WHEN failed_login_count + 1 >= 5 THEN now() + interval '15 minutes' ELSE locked_until END "
        'WHERE id = @id RETURNING (locked_until IS NOT NULL AND locked_until > now()) AS locked',
        {'id': user['id']},
      );
      if (r?['locked'] == true) throw ApiError(429, 'login_locked', _lockedMessage);
      throw ApiError(401, 'invalid_credentials', _genericLoginError);
    }

    await c.db.exec(
      'UPDATE users SET failed_login_count = 0, locked_until = NULL WHERE id = @id',
      {'id': user['id']},
    );

    // B1.2 & B2: Chỉ cấp vé chờ PIN (5 phút), KHÔNG cấp access_token cho tới khi qua bước PIN.
    final hasPin = user['has_pin'] == true;
    final uid = user['id'] as String;
    final pinTicket = c.jwt.issuePinTicket(
      uid,
      mode: hasPin ? 'verify' : 'setup',
      deviceName: device,
    );
    return jsonOk({
      'status': hasPin ? 'pin_required' : 'pin_setup_required',
      'pin_status': hasPin ? 'required' : 'setup_required',
      'pin_ticket': pinTicket,
      'pin_ticket_expires_in': 300,
      'pin_reset_required': user['pin_reset_required'] == true,
      'pin_locked_seconds': (user['pin_lock_sec'] as num?)?.toInt() ?? 0,
      'pin_failed_count': (user['pin_failed_count'] as num?)?.toInt() ?? 0,
      'user': _publicUser(user),
    });
  }

  /// Thiết lập PIN lần đầu (sau đăng ký hoặc đồng bộ âm thầm PIN cục bộ cho tài khoản cũ chưa có PIN trên máy chủ).
  Future<Response> _pinSetup(Request req) async {
    final bearer = _extractBearer(req);
    final ticket = bearer == null ? null : c.jwt.verifyPinTicket(bearer);
    if (ticket == null) {
      throw ApiError(
        401,
        'pin_session_expired',
        'Phiên chờ thiết lập mã PIN đã hết hạn (quá 5 phút). Vui lòng đăng nhập lại.',
      );
    }

    final body = await readJson(req);
    final pin = body['pin'] is String ? body['pin'] as String : '';
    final syncLocal = body['sync_local'] == true;
    final prob = pinProblem(pin, checkWeak: !syncLocal);
    if (prob != null) throw ApiError.badRequest(prob, 'weak_pin');

    final hashed = await hashPin(pin);
    final res = await c.db.tx<Object>((s) async {
      final u = await s.row(
        'SELECT id, full_name, email, phone, pin_hash, terms_accepted_at, terms_version, '
        'age_verified_at, min_age_confirmed, created_at '
        'FROM users WHERE id = @u FOR UPDATE',
        {'u': ticket.userId},
      );
      if (u == null) return ApiError.unauthorized();
      if (u['pin_hash'] != null) {
        return ApiError.conflict(
          'Tài khoản đã có mã PIN. Vui lòng nhập mã PIN để hoàn tất đăng nhập.',
          'pin_already_set',
        );
      }
      await s.run(
        'UPDATE users SET pin_hash = @h, pin_updated_at = now(), '
        'pin_failed_count = 0, pin_locked_until = NULL, pin_reset_required = FALSE '
        'WHERE id = @u',
        {'h': hashed, 'u': ticket.userId},
      );
      final tokens = await _issueTokens(s, ticket.userId, ticket.deviceName, null)..remove('_rid');
      final updated = {...u, 'has_pin': true};
      return {'user': _publicUser(updated), ...tokens};
    });
    if (res is ApiError) throw res;
    return jsonOk(res);
  }

  /// Kiểm tra mã PIN để hoàn tất đăng nhập (dùng pin_ticket) hoặc mở khóa ứng dụng (dùng access_token).
  Future<Response> _pinVerify(Request req) async {
    final bearer = _extractBearer(req);
    if (bearer == null) {
      throw ApiError(401, 'pin_session_expired', 'Phiên xác thực mã PIN đã hết hạn, vui lòng đăng nhập lại.');
    }
    final pinTicket = c.jwt.verifyPinTicket(bearer);
    final accessUid = pinTicket == null ? c.jwt.verifyAccess(bearer) : null;
    final uid = pinTicket?.userId ?? accessUid;
    if (uid == null) {
      throw ApiError(
        401,
        'pin_session_expired',
        'Phiên chờ mã PIN đã hết hạn (quá 5 phút). Vui lòng đăng nhập lại.',
      );
    }

    final body = await readJson(req);
    final rawPin = body['pin'] is String ? body['pin'] as String : '';
    final result = await _checkAndRecordPinAttempt(
      userId: uid,
      rawPin: rawPin,
      issueSessionOnSuccess: pinTicket != null,
      deviceName: pinTicket?.deviceName,
    );
    return jsonOk(result);
  }

  /// Đổi mã PIN khi đang đăng nhập sẵn sàng (cần access_token đã qua bước PIN).
  Future<Response> _pinChange(Request req) async {
    final body = await readJson(req);
    final currentPin = body['current_pin'] is String ? body['current_pin'] as String : '';
    final newPin = body['new_pin'] is String ? body['new_pin'] as String : '';
    final prob = pinProblem(newPin);
    if (prob != null) throw ApiError.badRequest(prob, 'weak_pin');

    await _checkAndRecordPinAttempt(
      userId: req.userId,
      rawPin: currentPin,
      issueSessionOnSuccess: false,
    );
    final hashed = await hashPin(newPin);
    await c.db.exec(
      'UPDATE users SET pin_hash = @h, pin_updated_at = now(), '
      'pin_failed_count = 0, pin_locked_until = NULL, pin_reset_required = FALSE WHERE id = @u',
      {'h': hashed, 'u': req.userId},
    );
    return jsonOk({'changed': true});
  }

  /// Bước 1 của "Quên mã PIN?" (B5): gửi mã xác minh 6 số tới email đã đăng ký.
  /// Không bao giờ cho đặt lại PIN chỉ bằng mật khẩu.
  Future<Response> _pinForgotRequest(Request req) async {
    final body = await readJson(req);
    final bearer = _extractBearer(req);
    String? uid;
    String? device = body['device_name'] is String ? (body['device_name'] as String).trim() : null;

    if (bearer != null) {
      final pt = c.jwt.verifyPinTicket(bearer);
      if (pt != null && (pt.mode == 'verify' || pt.mode == 'setup')) {
        uid = pt.userId;
        device ??= pt.deviceName;
      } else {
        uid = c.jwt.verifyAccess(bearer);
      }
    }

    // Khi phiên đã bị hủy sau 10 lần sai PIN hoặc pin_ticket hết hạn: cho phép xác thực lại bước 1 (định danh + mật khẩu)
    // để nhận mã xác minh qua email (vẫn bắt buộc xác minh email mới đặt lại được PIN).
    if (uid == null) {
      final rawId = (body['identifier'] is String ? body['identifier'] as String : '').trim();
      final pw = body['password'] is String ? body['password'] as String : '';
      if (rawId.isEmpty || pw.isEmpty) {
        throw ApiError(
          401,
          'pin_session_expired',
          'Phiên chờ đã hết hạn. Vui lòng đăng nhập lại bằng mật khẩu rồi chọn "Quên mã PIN?".',
        );
      }
      final isEmail = rawId.contains('@');
      final u = isEmail
          ? await c.db.one('SELECT id, password_hash FROM users WHERE lower(email) = @e', {'e': rawId.toLowerCase()})
          : (normalizeVnPhone(rawId) != null
              ? await c.db.one('SELECT id, password_hash FROM users WHERE phone = @p', {'p': normalizeVnPhone(rawId)})
              : null);
      if (u == null || !await verifyPassword(pw, u['password_hash'] as String)) {
        throw ApiError(401, 'invalid_credentials', _genericLoginError);
      }
      uid = u['id'] as String;
    }

    if (!_forgotByUser.hit(uid)) {
      throw ApiError(429, 'rate_limited', 'Bạn đã yêu cầu gửi mã quá nhiều lần. Vui lòng thử lại sau 15 phút.');
    }

    final user = await c.db.one('SELECT id, email FROM users WHERE id = @u', {'u': uid});
    if (user == null) throw ApiError.unauthorized();
    final email = (user['email'] as String?)?.trim() ?? '';
    if (email.isEmpty) {
      throw ApiError.badRequest(
        'Tài khoản này chưa có địa chỉ email đăng ký để nhận mã xác minh. Vui lòng liên hệ bộ phận hỗ trợ.',
        'no_registered_email',
      );
    }

    final code = randomDigits(6);
    final salt = randomHex(16);
    final codeHash = sha256Hex('$salt:$code');

    final rowId = await c.db.tx((s) async {
      await s.run(
        'UPDATE pin_reset_tokens SET used_at = now() WHERE user_id = @u AND used_at IS NULL',
        {'u': uid},
      );
      final r = await s.row(
        "INSERT INTO pin_reset_tokens (user_id, salt, code_hash, expires_at) "
        "VALUES (@u, @s, @h, now() + interval '10 minutes') RETURNING id",
        {'u': uid, 's': salt, 'h': codeHash},
      );
      return r!['id'] as String;
    });

    final delivery = await c.email.sendPinResetCode(toEmail: email, code: code);
    final forgotTicket = c.jwt.issuePinTicket(
      uid,
      mode: 'forgot:$rowId',
      deviceName: device,
      ttl: const Duration(minutes: 10),
    );

    return jsonOk({
      'masked_email': EmailService.maskEmail(email),
      'expires_in': 600,
      'delivery': delivery,
      'forgot_ticket': forgotTicket,
    });
  }

  /// Bước 2 của "Quên mã PIN?": kiểm tra mã xác minh 6 số gửi qua email.
  Future<Response> _pinForgotVerify(Request req) async {
    final body = await readJson(req);
    final rawTicket = _extractBearer(req) ?? (body['forgot_ticket'] is String ? body['forgot_ticket'] as String : null);
    final ticket = rawTicket == null ? null : c.jwt.verifyPinTicket(rawTicket);
    if (ticket == null || !ticket.mode.startsWith('forgot:')) {
      throw ApiError(401, 'reset_session_expired', 'Phiên xác minh email đã hết hạn. Vui lòng yêu cầu gửi mã mới.');
    }
    final resetId = ticket.mode.substring('forgot:'.length);
    final code = (body['code'] is String ? body['code'] as String : '').trim();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      throw ApiError.badRequest('Mã xác minh gồm đúng 6 chữ số', 'invalid_reset_code');
    }

    final res = await c.db.tx<Object>((s) async {
      final row = await s.row(
        'SELECT id, salt, code_hash, attempts, used_at, (expires_at <= now()) AS expired '
        'FROM pin_reset_tokens WHERE id = @id AND user_id = @u FOR UPDATE',
        {'id': resetId, 'u': ticket.userId},
      );
      if (row == null || row['used_at'] != null || row['expired'] == true) {
        return ApiError(400, 'reset_code_expired', 'Mã xác minh đã hết hạn hoặc không còn hiệu lực. Hãy gửi lại mã mới.');
      }
      final attempts = (row['attempts'] as num).toInt();
      if (attempts >= 5) {
        await s.run('UPDATE pin_reset_tokens SET used_at = now() WHERE id = @id', {'id': resetId});
        return ApiError(429, 'reset_code_exhausted', 'Bạn đã nhập sai mã xác minh 5 lần. Vui lòng yêu cầu gửi mã mới.');
      }

      final candidateHash = sha256Hex('${row['salt']}:$code');
      final matched = constEqString(candidateHash, row['code_hash'] as String);
      if (!matched) {
        final next = attempts + 1;
        await s.run(
          'UPDATE pin_reset_tokens SET attempts = @a::smallint, used_at = CASE WHEN @a::int >= 5 THEN now() ELSE used_at END WHERE id = @id',
          {'a': next, 'id': resetId},
        );
        if (next >= 5) {
          return ApiError(429, 'reset_code_exhausted', 'Bạn đã nhập sai mã xác minh 5 lần. Vui lòng yêu cầu gửi mã mới.');
        }
        return ApiError(
          400,
          'invalid_reset_code',
          'Mã xác minh không đúng. Còn ${5 - next} lần thử.',
          {'remaining_attempts': 5 - next},
        );
      }

      final resetToken = c.jwt.issuePinResetToken(ticket.userId, resetId, deviceName: ticket.deviceName);
      await s.run(
        'UPDATE pin_reset_tokens SET verified_at = now(), verify_token_hash = @vh WHERE id = @id',
        {'vh': sha256Hex(resetToken), 'id': resetId},
      );
      return {'reset_token': resetToken, 'expires_in': 300};
    });
    if (res is ApiError) throw res;
    return jsonOk(res);
  }

  /// Bước 3 của "Quên mã PIN?": đặt mã PIN mới sau khi email đã xác minh thành công.
  Future<Response> _pinForgotConfirm(Request req) async {
    final body = await readJson(req);
    final rawToken = _extractBearer(req) ?? (body['reset_token'] is String ? body['reset_token'] as String : null);
    final verified = rawToken == null ? null : c.jwt.verifyPinResetToken(rawToken);
    if (verified == null) {
      throw ApiError(401, 'reset_token_expired', 'Phiên đặt lại mã PIN đã hết hạn. Vui lòng xác minh lại email.');
    }

    final newPin = body['new_pin'] is String ? body['new_pin'] as String : '';
    final prob = pinProblem(newPin);
    if (prob != null) throw ApiError.badRequest(prob, 'weak_pin');

    final newPinHash = await hashPin(newPin);
    final tokenHash = sha256Hex(rawToken!);

    final res = await c.db.tx<Object>((s) async {
      final row = await s.row(
        'SELECT id, verify_token_hash, used_at, verified_at, (expires_at <= now()) AS expired '
        'FROM pin_reset_tokens WHERE id = @id AND user_id = @u FOR UPDATE',
        {'id': verified.resetId, 'u': verified.userId},
      );
      if (row == null ||
          row['used_at'] != null ||
          row['verified_at'] == null ||
          row['verify_token_hash'] == null ||
          !constEqString(tokenHash, row['verify_token_hash'] as String)) {
        return ApiError(400, 'invalid_reset_token', 'Yêu cầu đặt lại mã PIN không hợp lệ hoặc đã được sử dụng.');
      }

      await s.run('UPDATE pin_reset_tokens SET used_at = now() WHERE id = @id', {'id': verified.resetId});
      final u = await s.row(
        'UPDATE users SET pin_hash = @h, pin_updated_at = now(), '
        'pin_failed_count = 0, pin_locked_until = NULL, pin_reset_required = FALSE '
        'WHERE id = @u '
        'RETURNING id, full_name, email, phone, (pin_hash IS NOT NULL) AS has_pin, '
        'terms_accepted_at, terms_version, age_verified_at, min_age_confirmed, created_at',
        {'h': newPinHash, 'u': verified.userId},
      );
      // Thu hồi các phiên cũ trước khi cấp phiên mới đã qua PIN.
      await s.run(
        'UPDATE refresh_tokens SET revoked_at = now() WHERE user_id = @u AND revoked_at IS NULL',
        {'u': verified.userId},
      );
      final tokens = await _issueTokens(s, verified.userId, verified.deviceName, null)..remove('_rid');
      return {'user': _publicUser(u!), ...tokens};
    });
    if (res is ApiError) throw res;
    return jsonOk(res);
  }

  /// Quên mật khẩu bước 1: nhập email hoặc số điện thoại, server gửi mã 6 số tới email đã đăng ký.
  /// Phản hồi giống nhau dù tài khoản có tồn tại hay không (không cho dò tài khoản qua API này).
  Future<Response> _passwordForgotRequest(Request req) async {
    if (!_pwForgotByIp.hit(req.clientIp)) {
      throw ApiError(429, 'rate_limited', 'Bạn đã yêu cầu gửi mã quá nhiều lần. Vui lòng thử lại sau 15 phút.');
    }
    final body = await readJson(req);
    final rawId = (body['identifier'] is String ? body['identifier'] as String : '').trim();
    if (rawId.isEmpty || rawId.length > 255) {
      throw ApiError.badRequest('Vui lòng nhập email hoặc số điện thoại đã đăng ký', 'invalid_identifier');
    }
    final isEmail = rawId.contains('@');
    final phone = isEmail ? null : normalizeVnPhone(rawId);
    if (!isEmail && phone == null) {
      throw ApiError.badRequest('Email hoặc số điện thoại không đúng định dạng', 'invalid_identifier');
    }
    final key = isEmail ? rawId.toLowerCase() : phone!;
    final u = isEmail
        ? await c.db.one('SELECT id, email FROM users WHERE lower(email) = @e', {'e': key})
        : await c.db.one('SELECT id, email FROM users WHERE phone = @p', {'p': key});
    // Đếm theo tài khoản (nhập email hay SĐT của cùng tài khoản đều chung lượt); không có tài khoản thì đếm theo chuỗi đã nhập.
    if (!_pwForgotById.hit(u?['id'] as String? ?? key)) {
      throw ApiError(429, 'rate_limited', 'Bạn đã yêu cầu gửi mã quá nhiều lần. Vui lòng thử lại sau 15 phút.');
    }
    final email = (u?['email'] as String?)?.trim() ?? '';

    String ticket;
    if (u != null && email.isNotEmpty) {
      final uid = u['id'] as String;
      final created = await c.db.tx((s) => VerificationCodes.create(
            s,
            userId: uid,
            purpose: VerificationCodes.passwordReset,
            targetEmail: email,
          ));
      await c.email.sendPasswordResetCode(toEmail: email, code: created.code);
      ticket = c.jwt.issueCodeTicket(uid, VerificationCodes.passwordReset, created.id);
    } else {
      // Tài khoản không tồn tại: vẫn trả vé (trỏ tới bản ghi không có thật) để phản hồi trông như nhau.
      ticket = c.jwt.issueCodeTicket(const Uuid().v4(), VerificationCodes.passwordReset, const Uuid().v4());
    }
    return jsonOk({
      'message': 'Nếu tài khoản tồn tại, mã xác minh 6 số đã được gửi tới email đăng ký của tài khoản.',
      'expires_in': 600,
      // Chế độ gửi của server (cấu hình chung, giống nhau với mọi tài khoản): app chỉ hiện ghi chú hộp thư mô phỏng khi cần.
      'delivery': c.email.isRealEmailConfigured ? 'email' : 'simulated',
      'reset_ticket': ticket,
    });
  }

  /// Quên mật khẩu bước 2: nhập mã 6 số và mật khẩu mới. Đặt lại xong thì hủy mọi phiên đăng nhập;
  /// người dùng đăng nhập lại bằng mật khẩu mới và vẫn phải nhập mã PIN như bình thường.
  Future<Response> _passwordForgotConfirm(Request req) async {
    final body = await readJson(req);
    final rawTicket = _extractBearer(req) ?? (body['reset_ticket'] is String ? body['reset_ticket'] as String : null);
    final ticket = rawTicket == null ? null : c.jwt.verifyCodeTicket(rawTicket, VerificationCodes.passwordReset);
    if (ticket == null) {
      throw ApiError(401, 'reset_session_expired', 'Phiên đặt lại mật khẩu đã hết hạn. Vui lòng yêu cầu gửi mã mới.');
    }
    final pw = body['new_password'];
    if (pw is! String) throw ApiError.badRequest('Mật khẩu mới không hợp lệ', 'weak_password');
    final prob = passwordProblem(pw);
    if (prob != null) throw ApiError.badRequest(prob, 'weak_password');
    final code = (body['code'] is String ? body['code'] as String : '').trim();
    final hash = await hashPassword(pw);

    String? email;
    final res = await c.db.tx<Object>((s) async {
      final r = await VerificationCodes.consume(
        s,
        userId: ticket.userId,
        purpose: VerificationCodes.passwordReset,
        codeId: ticket.codeId,
        code: code,
      );
      if (r is ApiError) return r;
      final u = await s.row(
        'UPDATE users SET password_hash = @h, failed_login_count = 0, locked_until = NULL '
        'WHERE id = @u RETURNING email',
        {'h': hash, 'u': ticket.userId},
      );
      if (u == null) {
        return ApiError(400, 'code_expired', 'Mã xác minh đã hết hạn hoặc không còn hiệu lực. Hãy gửi lại mã mới.');
      }
      email = u['email'] as String?;
      // Mật khẩu có thể đã lộ: thu hồi mọi phiên và mã thiết bị nhận thông báo.
      await s.run('UPDATE refresh_tokens SET revoked_at = now() WHERE user_id = @u AND revoked_at IS NULL',
          {'u': ticket.userId});
      await s.run('DELETE FROM device_tokens WHERE user_id = @u', {'u': ticket.userId});
      return true;
    });
    if (res is ApiError) throw res;
    if (email != null) {
      await c.email.sendNotice(
        toEmail: email!,
        subject: 'Mật khẩu đã được đặt lại',
        text: 'Mật khẩu tài khoản SmartSpend của bạn vừa được đặt lại bằng mã xác minh email. '
            'Mọi thiết bị đã bị đăng xuất. Nếu không phải bạn, hãy đặt lại mật khẩu ngay.',
      );
    }
    return jsonOk({'changed': true});
  }

  /// Đổi mật khẩu khi đang đăng nhập (cần access token đã qua PIN và mật khẩu hiện tại).
  /// Giữ phiên đang dùng (nếu gửi kèm refresh_token), thu hồi phiên trên các thiết bị khác.
  Future<Response> _passwordChange(Request req) async {
    final uid = req.userId;
    final body = await readJson(req);
    final current = body['current_password'] is String ? body['current_password'] as String : '';
    final next = body['new_password'] is String ? body['new_password'] as String : '';
    final keepRefresh = body['refresh_token'] is String ? body['refresh_token'] as String : null;
    final prob = passwordProblem(next);
    if (prob != null) throw ApiError.badRequest(prob, 'weak_password');
    if (_pwChangeFails.count(uid) >= 5) {
      throw ApiError(
          429, 'rate_limited', 'Bạn đã nhập sai mật khẩu hiện tại quá nhiều lần. Vui lòng thử lại sau 15 phút.');
    }
    final u = await c.db.one('SELECT password_hash, email FROM users WHERE id = @u', {'u': uid});
    if (u == null) throw ApiError.unauthorized();
    if (!await verifyPassword(current, u['password_hash'] as String)) {
      _pwChangeFails.hit(uid);
      throw ApiError.badRequest('Mật khẩu hiện tại không đúng', 'invalid_current_password');
    }
    if (await verifyPassword(next, u['password_hash'] as String)) {
      throw ApiError.badRequest('Mật khẩu mới phải khác mật khẩu hiện tại', 'same_password');
    }
    final hash = await hashPassword(next);
    final revoked = await c.db.tx((s) async {
      await s.run('UPDATE users SET password_hash = @h WHERE id = @u', {'h': hash, 'u': uid});
      String? keepFamily;
      if (keepRefresh != null && keepRefresh.length == 64) {
        final row = await s.row(
          'SELECT family_id FROM refresh_tokens WHERE token_hash = @h AND user_id = @u',
          {'h': sha256Hex(keepRefresh), 'u': uid},
        );
        keepFamily = row?['family_id'] as String?;
      }
      final r = await s.row(
        'WITH x AS (UPDATE refresh_tokens SET revoked_at = now() WHERE user_id = @u AND revoked_at IS NULL '
        'AND (@f::uuid IS NULL OR family_id <> @f::uuid) RETURNING 1) SELECT count(*)::int AS n FROM x',
        {'u': uid, 'f': keepFamily},
      );
      return (r!['n'] as int);
    });
    final email = u['email'] as String?;
    if (email != null) {
      await c.email.sendNotice(
        toEmail: email,
        subject: 'Mật khẩu đã được thay đổi',
        text: 'Mật khẩu tài khoản SmartSpend của bạn vừa được đổi trong phần Cài đặt. '
            'Nếu không phải bạn, hãy dùng "Quên mật khẩu?" để đặt lại ngay.',
      );
    }
    return jsonOk({'changed': true, 'other_sessions_revoked': revoked});
  }

  /// Kiểm tra mã PIN với bộ đếm bền vững và khóa lũy tiến trên PostgreSQL (B4):
  /// sai 5 lần -> 30s; lần 6 -> 1p; lần 7 -> 5p; lần 8 -> 15p; lần 9 -> 1h; lần 10 -> hủy phiên & buộc Quên PIN.
  Future<Map<String, dynamic>> _checkAndRecordPinAttempt({
    required String userId,
    required String rawPin,
    required bool issueSessionOnSuccess,
    String? deviceName,
  }) async {
    final pre = await c.db.one(
      'SELECT pin_hash, pin_reset_required, pin_failed_count, '
      'GREATEST(0, CEIL(EXTRACT(EPOCH FROM (pin_locked_until - now()))))::int AS lock_sec '
      'FROM users WHERE id = @u',
      {'u': userId},
    );
    if (pre == null) throw ApiError.unauthorized();
    final storedHash = pre['pin_hash'] as String?;
    if (storedHash == null) {
      throw ApiError.badRequest('Tài khoản chưa thiết lập mã PIN', 'pin_not_set');
    }
    if (pre['pin_reset_required'] == true) {
      throw ApiError(
        423,
        'pin_reset_required',
        'Bạn đã nhập sai mã PIN 10 lần liên tiếp. Phiên đăng nhập đã bị hủy — vui lòng chọn "Quên mã PIN?" để xác minh email.',
        {'pin_reset_required': true, 'remaining_until_reset': 0},
      );
    }
    final preLock = (pre['lock_sec'] as num?)?.toInt() ?? 0;
    if (preLock > 0) {
      final fc = (pre['pin_failed_count'] as num).toInt();
      throw ApiError(
        429,
        'pin_locked',
        _lockMessage(preLock, 10 - fc),
        {
          'retry_after_seconds': preLock,
          'failed_count': fc,
          'remaining_until_reset': (10 - fc).clamp(0, 10),
        },
      );
    }

    // Luôn chạy bcrypt để giữ thời gian phản hồi đồng nhất, không lộ độ dài hay chữ số đúng.
    final formatValid = RegExp(r'^\d{6}$').hasMatch(rawPin);
    final pinMatched = await verifyPin(formatValid ? rawPin : '000000', storedHash) && formatValid;

    final res = await c.db.tx<Object>((s) async {
      final u = await s.row(
        'SELECT id, full_name, email, phone, pin_hash, pin_failed_count, pin_reset_required, '
        'GREATEST(0, CEIL(EXTRACT(EPOCH FROM (pin_locked_until - now()))))::int AS lock_sec, '
        'terms_accepted_at, terms_version, age_verified_at, min_age_confirmed, created_at '
        'FROM users WHERE id = @u FOR UPDATE',
        {'u': userId},
      );
      if (u == null) return ApiError.unauthorized();
      if (u['pin_reset_required'] == true) {
        return ApiError(
          423,
          'pin_reset_required',
          'Bạn đã nhập sai mã PIN 10 lần liên tiếp. Phiên đăng nhập đã bị hủy — vui lòng chọn "Quên mã PIN?" để xác minh email.',
          {'pin_reset_required': true, 'remaining_until_reset': 0},
        );
      }
      final lockSec = (u['lock_sec'] as num?)?.toInt() ?? 0;
      if (lockSec > 0) {
        final fc = (u['pin_failed_count'] as num).toInt();
        return ApiError(
          429,
          'pin_locked',
          _lockMessage(lockSec, 10 - fc),
          {
            'retry_after_seconds': lockSec,
            'failed_count': fc,
            'remaining_until_reset': (10 - fc).clamp(0, 10),
          },
        );
      }

      if (!pinMatched) {
        final nextCount = (u['pin_failed_count'] as num).toInt() + 1;
        final lockDur = pinLockDurationSeconds(nextCount);
        if (lockDur < 0) {
          // Sai đủ 10 lần: hủy mọi phiên của tài khoản và buộc Quên mã PIN qua email (B4).
          await s.run(
            'UPDATE users SET pin_failed_count = @c, pin_locked_until = NULL, pin_reset_required = TRUE WHERE id = @u',
            {'c': nextCount, 'u': userId},
          );
          await s.run(
            'UPDATE refresh_tokens SET revoked_at = now() WHERE user_id = @u AND revoked_at IS NULL',
            {'u': userId},
          );
          await s.run('DELETE FROM device_tokens WHERE user_id = @u', {'u': userId});
          return ApiError(
            423,
            'pin_reset_required',
            'Bạn đã nhập sai mã PIN 10 lần. Phiên đăng nhập đã bị hủy — vui lòng chọn "Quên mã PIN?" để xác minh email và đặt mã PIN mới.',
            {'pin_reset_required': true, 'failed_count': nextCount, 'remaining_until_reset': 0},
          );
        }
        if (lockDur > 0) {
          await s.run(
            'UPDATE users SET pin_failed_count = @c, pin_locked_until = now() + make_interval(secs => @sec) WHERE id = @u',
            {'c': nextCount, 'sec': lockDur, 'u': userId},
          );
          final remReset = 10 - nextCount;
          return ApiError(
            429,
            'pin_locked',
            _lockMessage(lockDur, remReset),
            {
              'retry_after_seconds': lockDur,
              'failed_count': nextCount,
              'remaining_until_reset': remReset,
            },
          );
        }
        await s.run('UPDATE users SET pin_failed_count = @c WHERE id = @u', {'c': nextCount, 'u': userId});
        final remLock = 5 - nextCount;
        final remReset = 10 - nextCount;
        return ApiError(
          401,
          'invalid_pin',
          'Mã PIN không đúng. Còn $remLock lần thử trước khi tạm khóa.',
          {
            'failed_count': nextCount,
            'remaining_before_lock': remLock,
            'remaining_until_reset': remReset,
          },
        );
      }

      await s.run(
        'UPDATE users SET pin_failed_count = 0, pin_locked_until = NULL, pin_reset_required = FALSE WHERE id = @u',
        {'u': userId},
      );
      if (!issueSessionOnSuccess) {
        return <String, dynamic>{'verified': true};
      }
      final tokens = await _issueTokens(s, userId, deviceName, null)..remove('_rid');
      return {'user': _publicUser({...u, 'has_pin': true}), ...tokens};
    });

    if (res is ApiError) throw res;
    return Map<String, dynamic>.from(res as Map);
  }

  static String _lockMessage(int seconds, int remainingUntilReset) {
    final waitLabel = seconds >= 3600
        ? '${(seconds / 3600).ceil()} giờ'
        : (seconds >= 60 ? '${(seconds / 60).ceil()} phút' : '$seconds giây');
    return 'Nhập sai quá nhiều lần. Vui lòng chờ $waitLabel rồi thử lại (còn $remainingUntilReset lần trước khi buộc đặt lại PIN qua email).';
  }

  static String? _extractBearer(Request req) {
    final h = req.headers['authorization'] ?? '';
    if (!h.startsWith('Bearer ')) return null;
    final t = h.substring(7).trim();
    return t.isEmpty ? null : t;
  }

  Future<Response> _refresh(Request req) async {
    final body = await readJson(req);
    final token = body['refresh_token'];
    if (token is! String || token.length != 64) throw ApiError.unauthorized();
    final hash = sha256Hex(token);

    final result = await c.db.tx<Object>((s) async {
      final row = await s.row(
          'SELECT rt.id, rt.user_id, rt.family_id, rt.device_name, rt.revoked_at, '
          '(rt.expires_at < now()) AS expired, u.pin_reset_required, (u.pin_hash IS NOT NULL) AS has_pin '
          'FROM refresh_tokens rt JOIN users u ON u.id = rt.user_id '
          'WHERE rt.token_hash = @h FOR UPDATE OF rt',
          {'h': hash});
      if (row == null) return ApiError.unauthorized();
      if (row['revoked_at'] != null) {
        await s.run(
            'UPDATE refresh_tokens SET revoked_at = now() WHERE user_id = @u AND revoked_at IS NULL',
            {'u': row['user_id']});
        await s.run('DELETE FROM device_tokens WHERE user_id = @u', {'u': row['user_id']});
        return ApiError(401, 'session_revoked', 'Phiên đăng nhập đã bị thu hồi, vui lòng đăng nhập lại');
      }
      if (row['expired'] == true || row['pin_reset_required'] == true || row['has_pin'] != true) {
        return ApiError.unauthorized();
      }
      final tokens = await _issueTokens(
          s, row['user_id'] as String, row['device_name'] as String?, row['family_id'] as String);
      await s.run('UPDATE refresh_tokens SET revoked_at = now(), replaced_by = @n WHERE id = @id',
          {'n': tokens['_rid'], 'id': row['id']});
      return tokens;
    });
    if (result is ApiError) throw result;
    final map = Map<String, dynamic>.from(result as Map)..remove('_rid');
    return jsonOk(map);
  }

  Future<Response> _logout(Request req) async {
    final body = await readJson(req);
    final token = body['refresh_token'];
    final push = body['push_token'];
    if (token is String && token.length == 64) {
      final row = await c.db.one(
          'SELECT user_id, family_id FROM refresh_tokens WHERE token_hash = @h',
          {'h': sha256Hex(token)});
      if (row != null) {
        await c.db.exec(
            'UPDATE refresh_tokens SET revoked_at = now() WHERE family_id = @f AND revoked_at IS NULL',
            {'f': row['family_id']});
        if (push is String && push.isNotEmpty) {
          await c.db.exec('DELETE FROM device_tokens WHERE user_id = @u AND push_token = @p',
              {'u': row['user_id'], 'p': push});
        }
      }
    }
    return noContent();
  }

  Future<Map<String, dynamic>> _issueTokens(
      Session s, String userId, String? device, String? family) async {
    final refresh = randomHex(32);
    final id = const Uuid().v4();
    await s.run(
        'INSERT INTO refresh_tokens (id, user_id, family_id, token_hash, device_name, expires_at) '
        'VALUES (@id, @u, @f, @h, @d, now() + make_interval(days => @days))',
        {
          'id': id,
          'u': userId,
          'f': family ?? const Uuid().v4(),
          'h': sha256Hex(refresh),
          'd': device,
          'days': c.config.refreshTtl.inDays,
        });
    return {
      'access_token': c.jwt.issueAccess(userId),
      'refresh_token': refresh,
      'expires_in': c.config.accessTtl.inSeconds,
      '_rid': id,
    };
  }
}
