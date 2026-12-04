import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/theme.dart';
import '../state/session.dart';
import '../widgets/common.dart';
import 'account_screens.dart';

/// Bàn phím PIN 6 số: ẩn hoàn toàn ký tự (chỉ hiện chấm tròn), không dùng TextField nên không bao giờ lộ gợi ý/autofill (B4).
class PinPad extends StatelessWidget {
  final int length;
  final String value;
  final ValueChanged<String> onChanged;
  final VoidCallback? onBiometric;
  final bool error;
  final bool disabled;

  const PinPad({
    super.key,
    required this.value,
    required this.onChanged,
    this.length = 6,
    this.onBiometric,
    this.error = false,
    this.disabled = false,
  });

  void _tap(String d) {
    if (disabled || value.length >= length) return;
    HapticFeedback.selectionClick();
    onChanged(value + d);
  }

  @override
  Widget build(BuildContext context) {
    final dots = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(length, (i) {
        final filled = i < value.length;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          margin: const EdgeInsets.symmetric(horizontal: 8),
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: filled ? (error ? context.expenseColor : context.cs.primary) : Colors.transparent,
            border: Border.all(
              color: error ? context.expenseColor : context.cs.outline.withValues(alpha: disabled ? 0.4 : 1),
              width: 1.6,
            ),
          ),
        );
      }),
    );
    Widget key(String d) => _Key(label: d, onTap: disabled ? null : () => _tap(d));
    return Opacity(
      opacity: disabled ? 0.45 : 1,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        dots,
        const SizedBox(height: 32),
        for (final row in [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9'],
        ])
          Row(mainAxisAlignment: MainAxisAlignment.center, children: row.map(key).toList()),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          onBiometric == null
              ? const SizedBox(width: 88, height: 76)
              : _Key(
                  icon: Icons.fingerprint,
                  onTap: disabled ? null : onBiometric,
                  semantic: 'Mở bằng sinh trắc học',
                ),
          key('0'),
          _Key(
            icon: Icons.backspace_outlined,
            semantic: 'Xóa',
            onTap: disabled
                ? null
                : () {
                    if (value.isNotEmpty) onChanged(value.substring(0, value.length - 1));
                  },
          ),
        ]),
      ]),
    );
  }
}

class _Key extends StatelessWidget {
  final String? label;
  final IconData? icon;
  final VoidCallback? onTap;
  final String? semantic;
  const _Key({this.label, this.icon, required this.onTap, this.semantic});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(6),
        child: Semantics(
          button: true,
          enabled: onTap != null,
          label: semantic ?? label,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: 76,
              height: 64,
              child: Center(
                child: icon != null
                    ? Icon(icon, size: 28)
                    : Text(label!, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w500)),
              ),
            ),
          ),
        ),
      );
}

String _formatWaitSeconds(int sec) {
  if (sec >= 3600) {
    final h = sec ~/ 3600;
    final m = (sec % 3600) ~/ 60;
    return m > 0 ? '$h giờ $m phút' : '$h giờ';
  }
  if (sec >= 60) {
    final m = sec ~/ 60;
    final s = sec % 60;
    return s > 0 ? '$m phút ${s.toString().padLeft(2, '0')} giây' : '$m phút';
  }
  return '$sec giây';
}

/// Màn nhập mã PIN 1 lần (KHÔNG có ô xác nhận):
/// - Khi [isLoginStep] = true: bước 2 bắt buộc của đăng nhập (B1.2, B2, B4, B5, B6 — tắt sinh trắc học, Back hủy đăng nhập, tự hủy sau 5 phút).
/// - Khi [isLoginStep] = false: khóa ứng dụng khi mở lại app hoặc quay lại từ nền sau khi đã đăng nhập (cho phép sinh trắc học nếu bật).
class LockScreen extends StatefulWidget {
  final bool isLoginStep;
  const LockScreen({super.key, this.isLoginStep = false});
  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  String _pin = '';
  String? _msg;
  bool _error = false, _busy = false, _bio = false;
  int _lockSec = 0;
  bool _resetRequired = false;
  int? _remUntilReset;
  Timer? _countdownTimer;
  Timer? _pendingIdleTimer;

  @override
  void initState() {
    super.initState();
    final s = context.read<Session>();
    _lockSec = s.pinLockedSeconds;
    _resetRequired = s.pinResetRequired;
    _remUntilReset = s.remainingUntilReset;
    if (_lockSec > 0) _startCountdown(_lockSec);

    if (widget.isLoginStep) {
      _armPendingTimeout(s);
    } else if (s.canUseBiometricUnlock) {
      final v = s.vault;
      v.biometricEnabled().then((on) async {
        if (!on || !await v.biometricAvailable()) return;
        if (!mounted || !context.read<Session>().canUseBiometricUnlock) return;
        setState(() => _bio = true);
        _tryBio();
      });
    }
  }

  void _armPendingTimeout(Session s) {
    _pendingIdleTimer?.cancel();
    final exp = s.pendingExpiresAt;
    if (exp == null) return;
    final rem = exp.difference(DateTime.now());
    if (rem <= Duration.zero) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) context.read<Session>().expirePendingIfNeeded();
      });
      return;
    }
    _pendingIdleTimer = Timer(rem + const Duration(milliseconds: 50), () {
      if (mounted) context.read<Session>().expirePendingIfNeeded();
    });
  }

  void _startCountdown(int seconds) {
    _countdownTimer?.cancel();
    setState(() => _lockSec = seconds);
    if (seconds <= 0) return;
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_lockSec <= 1) {
        t.cancel();
        setState(() {
          _lockSec = 0;
          _error = false;
          _msg = null;
        });
      } else {
        setState(() => _lockSec -= 1);
      }
    });
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _pendingIdleTimer?.cancel();
    super.dispose();
  }

  Future<void> _tryBio() async {
    if (_busy || widget.isLoginStep) return;
    _busy = true;
    await context.read<Session>().unlockWithBiometric();
    _busy = false;
  }

  Future<void> _onChanged(String v) async {
    if (_lockSec > 0 || _resetRequired) return;
    setState(() {
      _pin = v;
      _error = false;
    });
    if (v.length < 6 || _busy) return;
    setState(() => _busy = true);
    final s = context.read<Session>();
    final outcome = widget.isLoginStep ? await s.submitLoginPin(v) : await s.unlockWithPin(v);
    if (mounted) setState(() => _busy = false);
    if (!mounted || outcome.ok || outcome.sessionExpired) return;

    HapticFeedback.heavyImpact();
    setState(() {
      _pin = '';
      _error = true;
      _resetRequired = outcome.resetRequired;
      _remUntilReset = outcome.remainingUntilReset ?? _remUntilReset;
      _msg = outcome.message;
    });
    if (outcome.lockedSeconds > 0) {
      _startCountdown(outcome.lockedSeconds);
    }
  }

  void _openForgotPin() {
    final s = context.read<Session>();
    final emailHint = s.currentUser?['email'] as String?;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ForgotPinScreen(initialEmail: emailHint)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    final userEmail = (s.currentUser?['email'] as String?) ?? '';
    final defaultSubtitle = widget.isLoginStep
        ? (userEmail.isNotEmpty
            ? 'Bước 2/2 · Hoàn tất đăng nhập cho $userEmail'
            : 'Bước 2/2 · Nhập mã PIN để hoàn tất đăng nhập')
        : 'Để mở khóa SmartSpend';

    String statusText;
    bool isErr = _error || _lockSec > 0 || _resetRequired;
    if (_resetRequired) {
      statusText = _msg ??
          'Bạn đã nhập sai mã PIN 10 lần. Phiên đã bị hủy — vui lòng chọn "Quên mã PIN?" bên dưới để xác minh email và đặt mã PIN mới.';
    } else if (_lockSec > 0) {
      final extra = _remUntilReset != null ? ' (còn $_remUntilReset lần trước khi buộc đặt lại qua email)' : '';
      statusText = 'Tạm khóa nhập PIN: chờ ${_formatWaitSeconds(_lockSec)}$extra';
    } else {
      statusText = _msg ?? defaultSubtitle;
    }

    final content = Scaffold(
      appBar: widget.isLoginStep
          ? AppBar(
              leading: IconButton(
                tooltip: 'Hủy đăng nhập',
                icon: const Icon(Icons.arrow_back),
                onPressed: () => s.cancelPendingPin(),
              ),
              title: const Text('Xác thực mã PIN'),
            )
          : null,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: Column(children: [
              Icon(
                _resetRequired ? Icons.lock_reset_rounded : Icons.lock_rounded,
                size: 40,
                color: isErr ? context.expenseColor : context.cs.primary,
              ),
              const SizedBox(height: 12),
              Text('Nhập mã PIN', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: Text(
                  statusText,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: isErr ? context.expenseColor : context.muted),
                ),
              ),
              SizedBox(
                height: 30,
                child: _busy
                    ? const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
                    : null,
              ),
              PinPad(
                value: _pin,
                onChanged: _onChanged,
                error: isErr,
                disabled: _lockSec > 0 || _resetRequired || _busy,
                onBiometric: (!widget.isLoginStep && _bio) ? _tryBio : null,
              ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 12,
                runSpacing: 4,
                children: [
                  TextButton.icon(
                    key: const ValueKey('forgot_pin_button'),
                    onPressed: _busy ? null : _openForgotPin,
                    icon: const Icon(Icons.mark_email_read_outlined, size: 18),
                    label: const Text('Quên mã PIN?'),
                  ),
                  TextButton(
                    key: const ValueKey('switch_account_button'),
                    onPressed: _busy
                        ? null
                        : () => widget.isLoginStep
                            ? s.cancelPendingPin()
                            : s.logout(message: 'Đã đăng xuất khỏi tài khoản hiện tại.'),
                    child: const Text('Đăng nhập tài khoản khác'),
                  ),
                ],
              ),
            ]),
          ),
        ),
      ),
    );

    if (!widget.isLoginStep) return content;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.read<Session>().cancelPendingPin();
      },
      child: content,
    );
  }
}

/// Thiết lập mã PIN mới (sau khi đăng ký, tài khoản cũ chưa có PIN, hoặc đổi PIN trong Cài đặt).
/// Khi [changeOnly] = true: yêu cầu nhập PIN hiện tại trước, sau đó nhập + xác nhận PIN mới và đồng bộ máy chủ.
class SetupLockScreen extends StatefulWidget {
  final bool changeOnly;
  const SetupLockScreen({super.key, this.changeOnly = false});
  @override
  State<SetupLockScreen> createState() => _SetupLockScreenState();
}

class _SetupLockScreenState extends State<SetupLockScreen> {
  String _currentPin = '';
  String _first = '', _pin = '';
  String? _errorMessage;
  bool _enteringCurrent = false;
  bool _confirming = false, _error = false, _bioAvailable = false, _bio = true, _saving = false;
  Timer? _pendingIdleTimer;

  @override
  void initState() {
    super.initState();
    _enteringCurrent = widget.changeOnly;
    final s = context.read<Session>();
    if (!widget.changeOnly) {
      final exp = s.pendingExpiresAt;
      if (exp != null) {
        final rem = exp.difference(DateTime.now());
        if (rem <= Duration.zero) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) context.read<Session>().expirePendingIfNeeded();
          });
        } else {
          _pendingIdleTimer = Timer(rem + const Duration(milliseconds: 50), () {
            if (mounted) context.read<Session>().expirePendingIfNeeded();
          });
        }
      }
      s.vault.biometricAvailable().then((a) => mounted ? setState(() => _bioAvailable = a) : null);
    }
  }

  @override
  void dispose() {
    _pendingIdleTimer?.cancel();
    super.dispose();
  }

  Future<void> _onChanged(String v) async {
    setState(() {
      _pin = v;
      _error = false;
      _errorMessage = null;
    });
    if (v.length < 6 || _saving) return;

    if (_enteringCurrent) {
      setState(() {
        _currentPin = v;
        _pin = '';
        _enteringCurrent = false;
      });
      return;
    }

    if (!_confirming) {
      if (RegExp(r'^(\d)\1{5}$').hasMatch(v) || '0123456789'.contains(v) || '9876543210'.contains(v)) {
        setState(() {
          _pin = '';
          _error = true;
          _errorMessage = 'Mã PIN quá dễ đoán, hãy chọn mã khác';
        });
        return;
      }
      setState(() {
        _first = v;
        _pin = '';
        _confirming = true;
      });
      return;
    }

    if (v != _first) {
      HapticFeedback.heavyImpact();
      setState(() {
        _pin = '';
        _first = '';
        _confirming = false;
        _error = true;
        _errorMessage = 'Hai lần nhập mã PIN không khớp, hãy nhập lại';
      });
      return;
    }

    setState(() => _saving = true);
    final s = context.read<Session>();
    try {
      if (widget.changeOnly) {
        await s.changePin(currentPin: _currentPin, newPin: v);
        if (mounted) Navigator.pop(context, true);
      } else {
        await s.completeLockSetup(v, biometric: _bioAvailable && _bio);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _pin = '';
        _first = '';
        _confirming = false;
        if (widget.changeOnly && (e.code == 'invalid_pin' || e.code == 'pin_locked' || e.code == 'pin_reset_required')) {
          _enteringCurrent = true;
          _currentPin = '';
        }
        _error = true;
        _errorMessage = e.message;
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.read<Session>();
    final title = _enteringCurrent
        ? 'Nhập mã PIN hiện tại'
        : (_confirming ? 'Nhập lại mã PIN' : (widget.changeOnly ? 'Mã PIN mới' : 'Tạo mã PIN 6 số'));
    final sub = _error
        ? (_errorMessage ?? 'Mã PIN không hợp lệ, hãy thử lại')
        : (_enteringCurrent
            ? 'Xác thực mã PIN hiện tại trước khi đổi sang mã mới'
            : (_confirming
                ? 'Nhập lại mã PIN vừa chọn để xác nhận'
                : 'Mã PIN gắn với tài khoản của bạn để bảo vệ đăng nhập và dữ liệu tài chính'));

    final scaffold = Scaffold(
      appBar: widget.changeOnly
          ? AppBar(title: const Text('Đổi mã PIN'))
          : AppBar(
              leading: IconButton(
                tooltip: 'Hủy đăng nhập',
                icon: const Icon(Icons.arrow_back),
                onPressed: () => s.cancelPendingPin(),
              ),
              title: const Text('Thiết lập mã PIN'),
            ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: Column(children: [
              Icon(Icons.shield_rounded, size: 40, color: context.cs.primary),
              const SizedBox(height: 12),
              Text(title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(sub, textAlign: TextAlign.center, style: TextStyle(color: _error ? context.expenseColor : context.muted)),
              ),
              SizedBox(
                height: 28,
                child: _saving
                    ? const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
                    : null,
              ),
              PinPad(value: _pin, onChanged: _onChanged, error: _error, disabled: _saving),
              if (_bioAvailable && !widget.changeOnly)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: SwitchListTile(
                    value: _bio,
                    onChanged: (v) => setState(() => _bio = v),
                    title: const Text('Mở khóa nhanh bằng vân tay / khuôn mặt sau khi đã đăng nhập'),
                    secondary: const Icon(Icons.fingerprint),
                  ),
                ),
              if (!widget.changeOnly)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: TextButton(
                    onPressed: _saving ? null : () => s.cancelPendingPin(),
                    child: const Text('Đăng nhập tài khoản khác'),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );

    if (widget.changeOnly) return scaffold;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.read<Session>().cancelPendingPin();
      },
      child: scaffold,
    );
  }
}

/// Luồng "Quên mã PIN?" (B5):
/// Bắt buộc xác minh mã OTP 6 chữ số gửi tới email đã đăng ký rồi mới cho đặt mã PIN mới (nhập + xác nhận).
/// Không bao giờ cho đặt lại PIN chỉ bằng mật khẩu.
class ForgotPinScreen extends StatefulWidget {
  final String? initialEmail;
  const ForgotPinScreen({super.key, this.initialEmail});

  @override
  State<ForgotPinScreen> createState() => _ForgotPinScreenState();
}

enum _ForgotStage { needCredentials, enterOtp, setNewPin }

class _ForgotPinScreenState extends State<ForgotPinScreen> {
  final _idCtrl = TextEditingController();
  final _pwCtrl = TextEditingController();
  final _otpCtrl = TextEditingController();

  _ForgotStage _stage = _ForgotStage.enterOtp;
  bool _busy = false;
  String? _error;
  String? _maskedEmail;
  String? _delivery;
  String? _forgotTicket;
  String? _resetToken;

  // Bước tạo PIN mới (nhập + xác nhận)
  String _firstPin = '';
  String _pin = '';
  bool _confirmingPin = false;

  @override
  void initState() {
    super.initState();
    _idCtrl.text = widget.initialEmail ?? '';
    final s = context.read<Session>();
    final hasAuthTicket =
        (s.status == SessionStatus.awaitingPin && s.pendingTicket != null && s.pendingTicket!.isNotEmpty) ||
            (s.tokens.accessToken != null && s.tokens.accessToken!.isNotEmpty);
    if (hasAuthTicket) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _sendCode());
    } else {
      _stage = _ForgotStage.needCredentials;
    }
  }

  @override
  void dispose() {
    _idCtrl.dispose();
    _pwCtrl.dispose();
    _otpCtrl.dispose();
    super.dispose();
  }

  Future<void> _sendCode() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final s = context.read<Session>();
      final r = await s.requestForgotPinCode(
        identifier: _stage == _ForgotStage.needCredentials ? _idCtrl.text.trim() : null,
        password: _stage == _ForgotStage.needCredentials ? _pwCtrl.text : null,
      );
      if (!mounted) return;
      setState(() {
        _maskedEmail = r['masked_email'] as String?;
        _delivery = r['delivery'] as String?;
        _forgotTicket = r['forgot_ticket'] as String?;
        _otpCtrl.clear();
        _stage = _ForgotStage.enterOtp;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        if (e.code == 'pin_session_expired') {
          _stage = _ForgotStage.needCredentials;
        }
        _error = e.message;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyOtp() async {
    final code = _otpCtrl.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(() => _error = 'Nhập đủ mã xác minh 6 chữ số từ email');
      return;
    }
    if (_forgotTicket == null) {
      setState(() => _error = 'Hãy bấm "Gửi mã xác minh" trước');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final token = await context.read<Session>().verifyForgotPinCode(
            forgotTicket: _forgotTicket!,
            code: code,
          );
      if (!mounted) return;
      setState(() {
        _resetToken = token;
        _pin = '';
        _firstPin = '';
        _confirmingPin = false;
        _stage = _ForgotStage.setNewPin;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _onNewPinChanged(String v) async {
    setState(() {
      _pin = v;
      _error = null;
    });
    if (v.length < 6 || _busy) return;
    if (!_confirmingPin) {
      if (RegExp(r'^(\d)\1{5}$').hasMatch(v) || '0123456789'.contains(v) || '9876543210'.contains(v)) {
        setState(() {
          _pin = '';
          _error = 'Mã PIN quá dễ đoán, hãy chọn mã khác';
        });
        return;
      }
      setState(() {
        _firstPin = v;
        _pin = '';
        _confirmingPin = true;
      });
      return;
    }
    if (v != _firstPin) {
      HapticFeedback.heavyImpact();
      setState(() {
        _pin = '';
        _firstPin = '';
        _confirmingPin = false;
        _error = 'Hai lần nhập mã PIN mới không khớp, hãy nhập lại';
      });
      return;
    }
    setState(() => _busy = true);
    try {
      await context.read<Session>().confirmForgotPinReset(
            resetToken: _resetToken!,
            newPin: v,
          );
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _pin = '';
        _firstPin = '';
        _confirmingPin = false;
        _error = e.message;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Quên mã PIN')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: switch (_stage) {
                _ForgotStage.needCredentials => _buildCredentialStep(context),
                _ForgotStage.enterOtp => _buildOtpStep(context),
                _ForgotStage.setNewPin => _buildNewPinStep(context),
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCredentialStep(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Icon(Icons.mark_email_read_outlined, size: 42, color: context.cs.primary),
      const SizedBox(height: 12),
      Text(
        'Xác minh tài khoản để nhận mã email',
        style: Theme.of(context).textTheme.titleLarge,
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 6),
      Text(
        'Nhập email/số điện thoại và mật khẩu để hệ thống gửi mã xác minh 6 số tới email đã đăng ký (mật khẩu một mình không đặt lại được mã PIN).',
        style: TextStyle(color: context.muted),
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 18),
      if (_error != null) _ErrorNote(_error!),
      TextField(
        controller: _idCtrl,
        decoration: const InputDecoration(
          labelText: 'Email hoặc số điện thoại',
          prefixIcon: Icon(Icons.person_outline),
        ),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _pwCtrl,
        obscureText: true,
        decoration: const InputDecoration(
          labelText: 'Mật khẩu',
          prefixIcon: Icon(Icons.lock_outline),
        ),
      ),
      const SizedBox(height: 18),
      BusyButton(label: 'Gửi mã xác minh tới email', onPressed: _busy ? null : _sendCode),
      const SizedBox(height: 8),
      TextButton(
        onPressed: () async {
          final id = await Navigator.push<String>(
            context,
            MaterialPageRoute(builder: (_) => ForgotPasswordScreen(initialIdentifier: _idCtrl.text.trim())),
          );
          if (id == null || !mounted || !context.mounted) return;
          setState(() {
            _idCtrl.text = id;
            _pwCtrl.clear();
            _error = null;
          });
          showInfo(context, 'Đã đặt lại mật khẩu. Nhập mật khẩu mới để nhận mã đặt lại PIN.');
        },
        child: const Text('Quên cả mật khẩu?'),
      ),
    ]);
  }

  Widget _buildOtpStep(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Icon(Icons.mark_email_unread_outlined, size: 42, color: context.cs.primary),
      const SizedBox(height: 12),
      Text('Xác minh email', style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
      const SizedBox(height: 6),
      Text(
        _maskedEmail != null
            ? 'Chúng tôi đã gửi mã xác minh 6 chữ số tới $_maskedEmail (hiệu lực 10 phút).'
            : 'Đang gửi mã xác minh tới email đã đăng ký...',
        style: TextStyle(color: context.muted),
        textAlign: TextAlign.center,
      ),
      if (_delivery == 'simulated') ...[
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: context.cs.primaryContainer.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.science_outlined, size: 20),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Chế độ mô phỏng học thuật: xem mã xác minh 6 số trong cửa sổ log của Server hoặc tệp server/storage/simulated_mailbox.log.',
                style: TextStyle(fontSize: 13),
              ),
            ),
          ]),
        ),
      ],
      const SizedBox(height: 16),
      if (_error != null) _ErrorNote(_error!),
      TextField(
        key: const ValueKey('forgot_pin_otp_field'),
        controller: _otpCtrl,
        keyboardType: TextInputType.number,
        textAlign: TextAlign.center,
        maxLength: 6,
        enableSuggestions: false,
        autocorrect: false,
        autofillHints: const [],
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        style: Theme.of(context).textTheme.headlineSmall?.copyWith(letterSpacing: 6),
        decoration: const InputDecoration(
          labelText: 'Mã xác minh 6 chữ số',
          counterText: '',
        ),
        onSubmitted: (_) => _verifyOtp(),
      ),
      const SizedBox(height: 16),
      BusyButton(label: 'Xác minh mã', onPressed: _busy ? null : _verifyOtp),
      const SizedBox(height: 8),
      TextButton(
        onPressed: _busy ? null : _sendCode,
        child: const Text('Gửi lại mã xác minh'),
      ),
    ]);
  }

  Widget _buildNewPinStep(BuildContext context) {
    final title = _confirmingPin ? 'Nhập lại mã PIN mới' : 'Tạo mã PIN mới (6 số)';
    final sub = _error ??
        (_confirmingPin
            ? 'Nhập lại mã PIN mới vừa chọn để xác nhận'
            : 'Email đã được xác minh. Hãy chọn mã PIN 6 chữ số mới cho tài khoản.');
    return Column(children: [
      Icon(Icons.shield_rounded, size: 40, color: context.cs.primary),
      const SizedBox(height: 12),
      Text(title, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 6),
      Text(
        sub,
        textAlign: TextAlign.center,
        style: TextStyle(color: _error != null ? context.expenseColor : context.muted),
      ),
      const SizedBox(height: 20),
      PinPad(value: _pin, onChanged: _onNewPinChanged, error: _error != null, disabled: _busy),
    ]);
  }
}

class _ErrorNote extends StatelessWidget {
  final String text;
  const _ErrorNote(this.text);
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: context.expenseColor.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(children: [
          Icon(Icons.error_outline, color: context.expenseColor, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: TextStyle(color: context.expenseColor, fontSize: 13.5))),
        ]),
      );
}
