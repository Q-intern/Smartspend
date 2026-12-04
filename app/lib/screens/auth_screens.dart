import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/legal_config.dart';
import '../core/theme.dart';
import '../state/session.dart';
import '../widgets/common.dart';
import 'account_screens.dart';
import 'legal_screens.dart';

final _emailRe = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
final _vnPhoneRe = RegExp(r'^(?:0|\+84)([35789]\d{8})$');

/// Chuẩn hóa SĐT di động Việt Nam (10 chữ số bắt đầu bằng 0, hoặc +84 kèm 9 chữ số) về "+84...".
/// Trả về null nếu sai định dạng.
String? normalizeVnPhone(String? v) {
  if (v == null) return null;
  final compact = v.replaceAll(RegExp(r'\s+'), '');
  final m = _vnPhoneRe.firstMatch(compact);
  if (m == null) return null;
  return '+84${m.group(1)}';
}

/// Đổi SĐT chuẩn hóa "+84912345678" sang dạng hiển thị quen thuộc "0912345678".
String formatLocalVnPhone(String? phone) {
  if (phone == null || phone.isEmpty) return '';
  if (phone.startsWith('+84') && phone.length == 12) {
    return '0${phone.substring(3)}';
  }
  return phone;
}

String? emailRule(String? v) {
  final s = (v ?? '').trim().toLowerCase();
  if (s.isEmpty) return 'Nhập email';
  if (!_emailRe.hasMatch(s)) return 'Email không đúng định dạng';
  return null;
}

String? phoneRule(String? v) {
  final s = (v ?? '').trim();
  if (s.isEmpty) return 'Nhập số điện thoại';
  if (normalizeVnPhone(s) == null) {
    return 'Số điện thoại di động VN phải gồm 10 số bắt đầu bằng 0 (hoặc +84 kèm 9 số)';
  }
  return null;
}

/// Ô đăng nhập nhận cả Email hoặc SĐT di động Việt Nam.
String? loginIdentifierRule(String? v) {
  final s = (v ?? '').trim();
  if (s.isEmpty) return 'Nhập email hoặc số điện thoại';
  if (s.contains('@')) return emailRule(s);
  if (normalizeVnPhone(s) != null) return null;
  return 'Nhập email hoặc số điện thoại hợp lệ';
}

/// Kiểm tra mật khẩu ngay trên máy (server vẫn kiểm tra lại): tối thiểu 8 ký tự, có chữ và số.
String? passwordRule(String? v) {
  final s = v ?? '';
  if (s.length < 8) return 'Mật khẩu tối thiểu 8 ký tự';
  if (!RegExp(r'[A-Za-zÀ-ỹ]').hasMatch(s) || !RegExp(r'\d').hasMatch(s)) return 'Mật khẩu phải gồm cả chữ và số';
  return null;
}

class _AuthFrame extends StatelessWidget {
  final String title, subtitle;
  final List<Widget> children;
  const _AuthFrame({required this.title, required this.subtitle, required this.children});

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.asset('assets/images/logo.png', width: 48, height: 48),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text('SmartSpend', style: Theme.of(context).textTheme.titleLarge),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 28),
                  Text(title, style: Theme.of(context).textTheme.headlineSmall),
                  const SizedBox(height: 6),
                  Text(subtitle, style: TextStyle(color: context.muted)),
                  const SizedBox(height: 24),
                  ...children,
                ]),
              ),
            ),
          ),
        ),
      );
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _form = GlobalKey<FormState>();
  final _identifier = TextEditingController();
  final _pw = TextEditingController();
  bool _show = false;
  String? _error;
  String? _notice;

  @override
  void dispose() {
    _identifier.dispose();
    _pw.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _error = null;
      _notice = null;
    });
    try {
      final raw = _identifier.text.trim();
      final normalized = raw.contains('@') ? raw.toLowerCase() : (normalizeVnPhone(raw) ?? raw);
      await context.read<Session>().login(normalized, _pw.text);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e is ApiException ? e.message : e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final msg = context.watch<Session>().message;
    return _AuthFrame(
      title: 'Đăng nhập',
      subtitle: 'Chào mừng bạn quay lại.',
      children: [
        if (_notice != null && _error == null) _Banner(_notice!)
        else if (msg != null && _error == null) _Banner(msg),
        if (_error != null) _Banner(_error!, error: true),
        Form(
          key: _form,
          child: AutofillGroup(
            child: Column(children: [
              Semantics(
                label: 'Email hoặc số điện thoại',
                child: TextFormField(
                  controller: _identifier,
                  decoration: const InputDecoration(
                    labelText: 'Email hoặc số điện thoại',
                    prefixIcon: Icon(Icons.person_outline),
                  ),
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.username, AutofillHints.email, AutofillHints.telephoneNumber],
                  textInputAction: TextInputAction.next,
                  validator: loginIdentifierRule,
                ),
              ),
              const SizedBox(height: 12),
              Semantics(
                label: 'Mật khẩu',
                child: TextFormField(
                  controller: _pw,
                  obscureText: !_show,
                  autofillHints: const [AutofillHints.password],
                  decoration: InputDecoration(
                    labelText: 'Mật khẩu',
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      tooltip: _show ? 'Ẩn mật khẩu' : 'Hiện mật khẩu',
                      icon: Icon(_show ? Icons.visibility_off : Icons.visibility),
                      onPressed: () => setState(() => _show = !_show),
                    ),
                  ),
                  validator: (v) => (v ?? '').isEmpty ? 'Nhập mật khẩu' : null,
                  onFieldSubmitted: (_) => _submit(),
                ),
              ),
            ]),
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            key: const ValueKey('login_forgot_password'),
            onPressed: () async {
              final id = await Navigator.push<String>(
                context,
                MaterialPageRoute(builder: (_) => ForgotPasswordScreen(initialIdentifier: _identifier.text.trim())),
              );
              if (id == null || !mounted) return;
              setState(() {
                _identifier.text = id;
                _pw.clear();
                _error = null;
                _notice = 'Đã đặt lại mật khẩu. Hãy đăng nhập bằng mật khẩu mới (vẫn cần mã PIN).';
              });
            },
            child: const Text('Quên mật khẩu?'),
          ),
        ),
        const SizedBox(height: 8),
        BusyButton(label: 'Đăng nhập', onPressed: _submit),
        const SizedBox(height: 12),
        TextButton(
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const RegisterScreen())),
          child: const Text('Chưa có tài khoản? Đăng ký'),
        ),
        const SizedBox(height: 12),
        const LegalFooterLinks(),
      ],
    );
  }
}

/// Mục 8: Đăng ký với 2 ô bắt buộc Email + Số điện thoại và hộp kiểm đồng ý điều khoản.
class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});
  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _form = GlobalKey<FormState>();
  final _consentKey = GlobalKey();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _pw = TextEditingController();
  final _pw2 = TextEditingController();

  bool _agreed = false;
  bool _ageConfirmed = false;
  String? _consentError;
  String? _ageError;
  String? _emailServerError;
  String? _phoneServerError;
  String? _error;

  late final TapGestureRecognizer _termsTap;
  late final TapGestureRecognizer _policyTap;

  @override
  void initState() {
    super.initState();
    _termsTap = TapGestureRecognizer()..onTap = () => openLegalDoc(context, LegalDocKind.terms);
    _policyTap = TapGestureRecognizer()..onTap = () => openLegalDoc(context, LegalDocKind.privacy);
  }

  @override
  void dispose() {
    _termsTap.dispose();
    _policyTap.dispose();
    _name.dispose();
    _email.dispose();
    _phone.dispose();
    _pw.dispose();
    _pw2.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _error = null;
      _emailServerError = null;
      _phoneServerError = null;
      _consentError = _agreed ? null : 'Bạn cần đồng ý để tiếp tục';
      _ageError = _ageConfirmed ? null : 'Bạn cần xác nhận mình từ đủ ${LegalConfig.minAge} tuổi trở lên';
    });

    final formValid = _form.currentState!.validate();
    if (!_agreed || !_ageConfirmed) {
      final ctx = _consentKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
      }
      return;
    }
    if (!formValid) return;

    final normalizedEmail = _email.text.trim().toLowerCase();
    final normalizedPhone = normalizeVnPhone(_phone.text)!;

    try {
      final docSha = await LegalConfig.loadCombinedDocSha256();
      if (!mounted) return;
      await context.read<Session>().register(
            _name.text,
            normalizedEmail,
            normalizedPhone,
            _pw.text,
            termsAccepted: true,
            ageConfirmed: true,
            minAge: LegalConfig.minAge,
            termsVersion: LegalConfig.legalVersion,
            docSha256: docSha,
            appVersion: LegalConfig.appVersion,
            locale: 'vi',
          );
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        if (e.code == 'email_taken') {
          _emailServerError = e.message;
        } else if (e.code == 'phone_taken') {
          _phoneServerError = e.message;
        } else {
          _error = e.message;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final linkStyle = TextStyle(
      color: context.cs.primary,
      fontWeight: FontWeight.w600,
      decoration: TextDecoration.underline,
    );

    return _AuthFrame(
      title: 'Tạo tài khoản',
      subtitle: 'Dữ liệu tài chính của bạn được tách riêng và bảo vệ.',
      children: [
        if (_error != null) _Banner(_error!, error: true),
        Form(
          key: _form,
          child: AutofillGroup(
            child: Column(children: [
              Semantics(
                label: 'Họ tên',
                child: TextFormField(
                  controller: _name,
                  decoration: const InputDecoration(labelText: 'Họ tên', prefixIcon: Icon(Icons.person_outline)),
                  textCapitalization: TextCapitalization.words,
                  autofillHints: const [AutofillHints.name],
                  textInputAction: TextInputAction.next,
                  inputFormatters: const [MaxLengthFormatter(100)],
                  buildCounter: lengthCounter(_name, 100),
                  validator: (v) => (v ?? '').trim().isEmpty ? 'Nhập họ tên' : null,
                ),
              ),
              const SizedBox(height: 4),
              Semantics(
                label: 'Email',
                child: TextFormField(
                  key: const ValueKey('register_email_field'),
                  controller: _email,
                  decoration: InputDecoration(
                    labelText: 'Email',
                    prefixIcon: const Icon(Icons.mail_outline),
                    errorText: _emailServerError,
                  ),
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  textInputAction: TextInputAction.next,
                  onChanged: (_) {
                    if (_emailServerError != null) setState(() => _emailServerError = null);
                  },
                  validator: emailRule,
                ),
              ),
              const SizedBox(height: 12),
              Semantics(
                label: 'Số điện thoại',
                child: TextFormField(
                  key: const ValueKey('register_phone_field'),
                  controller: _phone,
                  decoration: InputDecoration(
                    labelText: 'Số điện thoại',
                    hintText: 'vd: 0912345678 hoặc +84912345678',
                    prefixIcon: const Icon(Icons.phone_outlined),
                    errorText: _phoneServerError,
                  ),
                  keyboardType: TextInputType.phone,
                  autofillHints: const [AutofillHints.telephoneNumber],
                  textInputAction: TextInputAction.next,
                  onChanged: (_) {
                    if (_phoneServerError != null) setState(() => _phoneServerError = null);
                  },
                  validator: phoneRule,
                ),
              ),
              const SizedBox(height: 12),
              Semantics(
                label: 'Mật khẩu',
                child: TextFormField(
                  key: const ValueKey('register_pw_field'),
                  controller: _pw,
                  obscureText: true,
                  autofillHints: const [AutofillHints.newPassword],
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'Mật khẩu',
                    helperText: 'Tối thiểu 8 ký tự, gồm cả chữ và số',
                    prefixIcon: Icon(Icons.lock_outline),
                  ),
                  validator: passwordRule,
                ),
              ),
              const SizedBox(height: 12),
              Semantics(
                label: 'Xác nhận mật khẩu',
                child: TextFormField(
                  key: const ValueKey('register_pw2_field'),
                  controller: _pw2,
                  obscureText: true,
                  autofillHints: const [AutofillHints.newPassword],
                  textInputAction: TextInputAction.done,
                  decoration: const InputDecoration(labelText: 'Xác nhận mật khẩu', prefixIcon: Icon(Icons.lock_outline)),
                  validator: (v) => v == _pw.text ? null : 'Mật khẩu xác nhận không khớp',
                ),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 16),
        Column(
          key: _consentKey,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const BeforeConsentCard(),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 48,
                    height: 48,
                    child: Checkbox(
                      key: const ValueKey('register_consent_checkbox'),
                      value: _agreed,
                      onChanged: (v) => setState(() {
                        _agreed = v ?? false;
                        if (_agreed) _consentError = null;
                      }),
                    ),
                  ),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        style: Theme.of(context).textTheme.bodyMedium,
                        children: [
                          const TextSpan(text: 'Tôi đã đọc và đồng ý với '),
                          TextSpan(
                            text: 'Điều khoản sử dụng',
                            style: linkStyle,
                            recognizer: _termsTap,
                          ),
                          const TextSpan(text: ' và '),
                          TextSpan(
                            text: 'Chính sách chia sẻ và bảo vệ dữ liệu cá nhân',
                            style: linkStyle,
                            recognizer: _policyTap,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (_consentError != null)
              Padding(
                padding: const EdgeInsets.only(left: 12, top: 2),
                child: Text(
                  _consentError!,
                  style: TextStyle(color: context.expenseColor, fontSize: 12.5, fontWeight: FontWeight.w500),
                ),
              ),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 48,
                    height: 48,
                    child: Checkbox(
                      key: const ValueKey('register_age_checkbox'),
                      value: _ageConfirmed,
                      onChanged: (v) => setState(() {
                        _ageConfirmed = v ?? false;
                        if (_ageConfirmed) _ageError = null;
                      }),
                    ),
                  ),
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() {
                        _ageConfirmed = !_ageConfirmed;
                        if (_ageConfirmed) _ageError = null;
                      }),
                      child: Text(
                        'Tôi xác nhận mình từ đủ ${LegalConfig.minAge} tuổi trở lên',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (_ageError != null)
              Padding(
                padding: const EdgeInsets.only(left: 12, top: 2),
                child: Text(
                  _ageError!,
                  style: TextStyle(color: context.expenseColor, fontSize: 12.5, fontWeight: FontWeight.w500),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        BusyButton(label: 'Đăng ký', onPressed: _submit),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Đã có tài khoản? Đăng nhập')),
      ],
    );
  }
}

class _Banner extends StatelessWidget {
  final String text;
  final bool error;
  const _Banner(this.text, {this.error = false});
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: (error ? context.expenseColor : context.warnColor).withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(children: [
          Icon(error ? Icons.error_outline : Icons.info_outline, color: error ? context.expenseColor : context.warnColor),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ]),
      );
}
