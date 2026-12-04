import 'dart:io' show Directory, File;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/api_client.dart';
import '../core/theme.dart';
import '../state/app_data.dart';
import '../state/session.dart';
import '../widgets/common.dart';
import 'auth_screens.dart';

/// Các màn hình quản lý tài khoản:
/// - Quên mật khẩu (từ màn Đăng nhập): mã 6 số gửi qua email đăng ký -> đặt mật khẩu mới.
/// - Tài khoản: đổi mật khẩu, đổi email (xác minh email mới), đổi số điện thoại.
/// - Quyền với dữ liệu: tải bản sao dữ liệu (JSON), xóa tài khoản.

class _Note extends StatelessWidget {
  final String text;
  final bool error;
  const _Note(this.text, {this.error = false});
  @override
  Widget build(BuildContext context) {
    final color = error ? context.expenseColor : context.cs.primary;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(error ? Icons.error_outline : Icons.info_outline, color: color, size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: TextStyle(color: error ? color : null, fontSize: 13.5))),
      ]),
    );
  }
}

class _Page extends StatelessWidget {
  final String title;
  final IconData icon;
  final String heading;
  final String description;
  final List<Widget> children;
  const _Page({
    required this.title,
    required this.icon,
    required this.heading,
    required this.description,
    required this.children,
  });
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Icon(icon, size: 42, color: context.cs.primary),
                  const SizedBox(height: 12),
                  Text(heading, style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
                  const SizedBox(height: 6),
                  Text(description, style: TextStyle(color: context.muted), textAlign: TextAlign.center),
                  const SizedBox(height: 18),
                  ...children,
                ]),
              ),
            ),
          ),
        ),
      );
}

/// Ô mật khẩu có nút ẩn/hiện.
class _PasswordField extends StatefulWidget {
  final TextEditingController controller;
  final String label;
  final String? Function(String?)? validator;
  final Key? fieldKey;
  final List<String> autofill;
  const _PasswordField({
    required this.controller,
    required this.label,
    this.validator,
    this.fieldKey,
    this.autofill = const [],
  });
  @override
  State<_PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<_PasswordField> {
  bool _show = false;
  @override
  Widget build(BuildContext context) => TextFormField(
        key: widget.fieldKey,
        controller: widget.controller,
        obscureText: !_show,
        autofillHints: widget.autofill,
        decoration: InputDecoration(
          labelText: widget.label,
          prefixIcon: const Icon(Icons.lock_outline),
          suffixIcon: IconButton(
            tooltip: _show ? 'Ẩn mật khẩu' : 'Hiện mật khẩu',
            icon: Icon(_show ? Icons.visibility_off : Icons.visibility),
            onPressed: () => setState(() => _show = !_show),
          ),
        ),
        validator: widget.validator ?? (v) => (v ?? '').isEmpty ? 'Nhập ${widget.label.toLowerCase()}' : null,
      );
}

Widget _codeField(BuildContext context, TextEditingController c, {Key? key, VoidCallback? onSubmitted}) =>
    TextFormField(
      key: key,
      controller: c,
      keyboardType: TextInputType.number,
      textAlign: TextAlign.center,
      maxLength: 6,
      enableSuggestions: false,
      autocorrect: false,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      style: Theme.of(context).textTheme.headlineSmall?.copyWith(letterSpacing: 6),
      decoration: const InputDecoration(labelText: 'Mã xác minh 6 chữ số', counterText: ''),
      validator: (v) => RegExp(r'^\d{6}$').hasMatch(v ?? '') ? null : 'Mã xác minh gồm đúng 6 chữ số',
      onFieldSubmitted: onSubmitted == null ? null : (_) => onSubmitted(),
    );

const _simulatedHint =
    'Chế độ mô phỏng học thuật (máy chủ chưa cấu hình gửi email thật): xem mã 6 số trong cửa sổ log của Server '
    'hoặc tệp server/storage/simulated_mailbox.log.';

String _errText(Object e) => e is ApiException ? e.message : 'Có lỗi xảy ra, vui lòng thử lại.';

// ---------------------------------------------------------------------------
// Quên mật khẩu
// ---------------------------------------------------------------------------

/// Quên mật khẩu: nhập email/SĐT -> nhận mã qua email đăng ký -> nhập mã và mật khẩu mới.
/// Xong thì quay lại màn Đăng nhập (trả về định danh đã nhập để điền sẵn).
class ForgotPasswordScreen extends StatefulWidget {
  final String? initialIdentifier;
  const ForgotPasswordScreen({super.key, this.initialIdentifier});
  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final _form = GlobalKey<FormState>();
  final _id = TextEditingController();
  final _code = TextEditingController();
  final _pw = TextEditingController();
  final _pw2 = TextEditingController();
  String? _ticket;
  String? _delivery;
  String? _error;
  String? _info;

  @override
  void initState() {
    super.initState();
    _id.text = widget.initialIdentifier ?? '';
  }

  @override
  void dispose() {
    _id.dispose();
    _code.dispose();
    _pw.dispose();
    _pw2.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_ticket == null && !_form.currentState!.validate()) return;
    setState(() => _error = null);
    try {
      final raw = _id.text.trim();
      final id = raw.contains('@') ? raw.toLowerCase() : (normalizeVnPhone(raw) ?? raw);
      final r = await context.read<Session>().requestPasswordReset(id);
      if (!mounted) return;
      setState(() {
        _ticket = r.ticket;
        _delivery = r.delivery;
        _code.clear();
        _info = 'Nếu tài khoản tồn tại, mã xác minh 6 chữ số đã được gửi tới email đăng ký của tài khoản '
            '(hiệu lực 10 phút). Hãy kiểm tra cả hộp thư rác.';
      });
    } catch (e) {
      if (mounted) setState(() => _error = _errText(e));
    }
  }

  Future<void> _confirm() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _error = null);
    try {
      await context.read<Session>().confirmPasswordReset(
            resetTicket: _ticket!,
            code: _code.text,
            newPassword: _pw.text,
          );
      if (!mounted) return;
      Navigator.pop(context, _id.text.trim());
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        // Mã hết hạn hoặc bị hủy do sai 5 lần: quay lại bước xin mã.
        if (e.code == 'code_expired' || e.code == 'code_exhausted' || e.code == 'reset_session_expired') {
          _ticket = null;
          _info = null;
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = _errText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final step2 = _ticket != null;
    return _Page(
      title: 'Quên mật khẩu',
      icon: step2 ? Icons.mark_email_unread_outlined : Icons.lock_reset,
      heading: step2 ? 'Đặt mật khẩu mới' : 'Lấy lại mật khẩu',
      description: step2
          ? 'Nhập mã xác minh nhận được qua email và mật khẩu mới. Sau khi đặt lại, mọi thiết bị sẽ bị đăng xuất; '
              'lần đăng nhập tiếp theo vẫn cần mã PIN.'
          : 'Nhập email hoặc số điện thoại đã đăng ký. Mã xác minh luôn được gửi tới email của tài khoản.',
      children: [
        if (_error != null) _Note(_error!, error: true),
        if (_info != null && step2) _Note(_info!),
        if (step2 && _delivery == 'simulated') const _Note(_simulatedHint),
        Form(
          key: _form,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (!step2)
              TextFormField(
                key: const ValueKey('forgot_pw_identifier'),
                controller: _id,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'Email hoặc số điện thoại',
                  prefixIcon: Icon(Icons.person_outline),
                ),
                validator: loginIdentifierRule,
                onFieldSubmitted: (_) => _send(),
              )
            else ...[
              _codeField(context, _code, key: const ValueKey('forgot_pw_code')),
              const SizedBox(height: 12),
              _PasswordField(
                fieldKey: const ValueKey('forgot_pw_new'),
                controller: _pw,
                label: 'Mật khẩu mới',
                validator: passwordRule,
                autofill: const [AutofillHints.newPassword],
              ),
              const SizedBox(height: 12),
              _PasswordField(
                fieldKey: const ValueKey('forgot_pw_new2'),
                controller: _pw2,
                label: 'Nhập lại mật khẩu mới',
                validator: (v) => v != _pw.text ? 'Mật khẩu nhập lại không khớp' : null,
              ),
            ],
          ]),
        ),
        const SizedBox(height: 18),
        if (!step2)
          BusyButton(label: 'Gửi mã xác minh', onPressed: _send)
        else ...[
          BusyButton(label: 'Đặt lại mật khẩu', onPressed: _confirm),
          const SizedBox(height: 8),
          TextButton(onPressed: _send, child: const Text('Gửi lại mã')),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Tài khoản
// ---------------------------------------------------------------------------

/// Cài đặt → Tài khoản: họ tên, email, số điện thoại, mật khẩu.
class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key});

  Future<void> _editName(BuildContext context, String current) async {
    final ctrl = TextEditingController(text: current);
    final name = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Chỉnh sửa họ tên'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 100,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Họ tên'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Hủy')),
          FilledButton(onPressed: () => Navigator.pop(c, ctrl.text.trim()), child: const Text('Lưu')),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null || name.isEmpty || name == current || !context.mounted) return;
    try {
      final res = await context.read<ApiClient>().patch('/me', {'full_name': name});
      if (!context.mounted) return;
      context.read<AppData>().applyUpdatedMe(Map<String, dynamic>.from(res as Map));
      showInfo(context, 'Đã cập nhật họ tên');
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = context.watch<AppData>().me ?? const <String, dynamic>{};
    final name = (me['full_name'] as String?) ?? '';
    final email = (me['email'] as String?) ?? '';
    final phone = (me['phone'] as String?) ?? '';
    return Scaffold(
      appBar: AppBar(title: const Text('Tài khoản')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [
        const SectionTitle('Thông tin đăng nhập'),
        Card(
          child: Column(children: [
            ListTile(
              key: const ValueKey('account_name'),
              leading: const Icon(Icons.person_outline),
              title: const Text('Họ tên'),
              subtitle: Text(name),
              trailing: const Icon(Icons.edit_outlined),
              onTap: () => _editName(context, name),
            ),
            ListTile(
              key: const ValueKey('account_email'),
              leading: const Icon(Icons.alternate_email),
              title: const Text('Email'),
              subtitle: Text(email.isEmpty ? 'Chưa có' : email),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                final ok = await Navigator.push<bool>(
                    context, MaterialPageRoute(builder: (_) => const ChangeEmailScreen()));
                if (ok == true && context.mounted) showInfo(context, 'Đã đổi email');
              },
            ),
            ListTile(
              key: const ValueKey('account_phone'),
              leading: const Icon(Icons.phone_iphone),
              title: const Text('Số điện thoại'),
              subtitle: Text(phone.isEmpty ? 'Chưa có' : formatLocalVnPhone(phone)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                final ok = await Navigator.push<bool>(
                    context, MaterialPageRoute(builder: (_) => const ChangePhoneScreen()));
                if (ok == true && context.mounted) showInfo(context, 'Đã đổi số điện thoại');
              },
            ),
            ListTile(
              key: const ValueKey('account_password'),
              leading: const Icon(Icons.password),
              title: const Text('Mật khẩu'),
              subtitle: const Text('Đổi mật khẩu đăng nhập'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openChangePassword(context),
            ),
          ]),
        ),
        const SectionTitle('Dữ liệu của bạn'),
        Card(
          child: Column(children: [
            ListTile(
              leading: const Icon(Icons.download_outlined),
              title: const Text('Tải bản sao dữ liệu'),
              subtitle: const Text('Tệp JSON gồm hồ sơ, ví, giao dịch, ngân sách, cảnh báo và lịch sử đồng ý'),
              onTap: () => exportMyDataFlow(context),
            ),
            ListTile(
              leading: Icon(Icons.delete_forever_outlined, color: context.expenseColor),
              title: Text('Xóa tài khoản', style: TextStyle(color: context.expenseColor)),
              subtitle: const Text('Xóa vĩnh viễn tài khoản và toàn bộ dữ liệu'),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DeleteAccountScreen())),
            ),
          ]),
        ),
      ]),
    );
  }
}

/// Mở màn Đổi mật khẩu và báo kết quả.
Future<void> openChangePassword(BuildContext context) async {
  final revoked = await Navigator.push<int>(context, MaterialPageRoute(builder: (_) => const ChangePasswordScreen()));
  if (revoked == null || !context.mounted) return;
  showInfo(
    context,
    revoked > 0 ? 'Đã đổi mật khẩu. $revoked phiên trên thiết bị khác đã bị đăng xuất.' : 'Đã đổi mật khẩu',
  );
}

/// Đổi mật khẩu (cần mật khẩu hiện tại). Giữ phiên trên máy này, đăng xuất các máy khác.
class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({super.key});
  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final _form = GlobalKey<FormState>();
  final _cur = TextEditingController();
  final _pw = TextEditingController();
  final _pw2 = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _cur.dispose();
    _pw.dispose();
    _pw2.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _error = null);
    try {
      final n = await context.read<Session>().changePassword(currentPassword: _cur.text, newPassword: _pw.text);
      if (mounted) Navigator.pop(context, n);
    } catch (e) {
      if (mounted) setState(() => _error = _errText(e));
    }
  }

  @override
  Widget build(BuildContext context) => _Page(
        title: 'Đổi mật khẩu',
        icon: Icons.password,
        heading: 'Đổi mật khẩu',
        description: 'Mật khẩu mới tối thiểu 8 ký tự, có cả chữ và số. Các thiết bị khác đang đăng nhập sẽ bị đăng xuất.',
        children: [
          if (_error != null) _Note(_error!, error: true),
          Form(
            key: _form,
            child: Column(children: [
              _PasswordField(
                fieldKey: const ValueKey('change_pw_current'),
                controller: _cur,
                label: 'Mật khẩu hiện tại',
                autofill: const [AutofillHints.password],
              ),
              const SizedBox(height: 12),
              _PasswordField(
                fieldKey: const ValueKey('change_pw_new'),
                controller: _pw,
                label: 'Mật khẩu mới',
                validator: (v) => passwordRule(v) ?? (v == _cur.text ? 'Mật khẩu mới phải khác mật khẩu hiện tại' : null),
                autofill: const [AutofillHints.newPassword],
              ),
              const SizedBox(height: 12),
              _PasswordField(
                fieldKey: const ValueKey('change_pw_new2'),
                controller: _pw2,
                label: 'Nhập lại mật khẩu mới',
                validator: (v) => v != _pw.text ? 'Mật khẩu nhập lại không khớp' : null,
              ),
            ]),
          ),
          const SizedBox(height: 18),
          BusyButton(label: 'Đổi mật khẩu', onPressed: _submit),
        ],
      );
}

/// Đổi email: nhập email mới + mật khẩu -> mã gửi tới email mới -> nhập mã.
class ChangeEmailScreen extends StatefulWidget {
  const ChangeEmailScreen({super.key});
  @override
  State<ChangeEmailScreen> createState() => _ChangeEmailScreenState();
}

class _ChangeEmailScreenState extends State<ChangeEmailScreen> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _pw = TextEditingController();
  final _code = TextEditingController();
  String? _masked;
  String? _delivery;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _pw.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _request() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _error = null);
    try {
      final r = await context.read<Session>().requestEmailChange(
            newEmail: _email.text.trim().toLowerCase(),
            password: _pw.text,
          );
      if (mounted) {
        setState(() {
          _masked = r.masked;
          _delivery = r.delivery;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = _errText(e));
    }
  }

  Future<void> _confirm() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _error = null);
    try {
      final me = await context.read<Session>().confirmEmailChange(_code.text);
      if (!mounted) return;
      context.read<AppData>().applyUpdatedMe(me);
      Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        if (e.code == 'code_expired' || e.code == 'code_exhausted') _masked = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = _errText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = (context.watch<AppData>().me?['email'] as String?) ?? '';
    final step2 = _masked != null;
    return _Page(
      title: 'Đổi email',
      icon: step2 ? Icons.mark_email_unread_outlined : Icons.alternate_email,
      heading: step2 ? 'Xác minh email mới' : 'Đổi email đăng nhập',
      description: step2
          ? 'Mã xác minh 6 chữ số đã được gửi tới $_masked (hiệu lực 10 phút). Email cũ sẽ nhận thư báo sau khi đổi xong.'
          : 'Email hiện tại: ${current.isEmpty ? 'chưa có' : current}. Email mới dùng để đăng nhập và nhận mã '
              'quên mật khẩu, quên mã PIN.',
      children: [
        if (_error != null) _Note(_error!, error: true),
        if (step2 && _delivery == 'simulated') const _Note(_simulatedHint),
        Form(
          key: _form,
          child: Column(children: [
            if (!step2) ...[
              TextFormField(
                key: const ValueKey('change_email_new'),
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Email mới', prefixIcon: Icon(Icons.alternate_email)),
                validator: (v) =>
                    emailRule(v) ??
                    ((v ?? '').trim().toLowerCase() == current.toLowerCase() ? 'Email mới trùng email hiện tại' : null),
              ),
              const SizedBox(height: 12),
              _PasswordField(
                fieldKey: const ValueKey('change_email_pw'),
                controller: _pw,
                label: 'Mật khẩu',
                autofill: const [AutofillHints.password],
              ),
            ] else
              _codeField(context, _code, key: const ValueKey('change_email_code'), onSubmitted: _confirm),
          ]),
        ),
        const SizedBox(height: 18),
        if (!step2)
          BusyButton(label: 'Gửi mã tới email mới', onPressed: _request)
        else ...[
          BusyButton(label: 'Xác nhận đổi email', onPressed: _confirm),
          const SizedBox(height: 8),
          TextButton(onPressed: () => setState(() => _masked = null), child: const Text('Nhập lại email mới')),
        ],
      ],
    );
  }
}

/// Đổi số điện thoại (xác nhận bằng mật khẩu).
class ChangePhoneScreen extends StatefulWidget {
  const ChangePhoneScreen({super.key});
  @override
  State<ChangePhoneScreen> createState() => _ChangePhoneScreenState();
}

class _ChangePhoneScreenState extends State<ChangePhoneScreen> {
  final _form = GlobalKey<FormState>();
  final _phone = TextEditingController();
  final _pw = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _phone.dispose();
    _pw.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _error = null);
    try {
      final me = await context.read<Session>().changePhone(
            phone: normalizeVnPhone(_phone.text) ?? _phone.text.trim(),
            password: _pw.text,
          );
      if (!mounted) return;
      context.read<AppData>().applyUpdatedMe(me);
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = _errText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = (context.watch<AppData>().me?['phone'] as String?) ?? '';
    return _Page(
      title: 'Đổi số điện thoại',
      icon: Icons.phone_iphone,
      heading: 'Đổi số điện thoại',
      description: 'Số hiện tại: ${current.isEmpty ? 'chưa có' : formatLocalVnPhone(current)}. '
          'Số mới dùng để đăng nhập thay cho email.',
      children: [
        if (_error != null) _Note(_error!, error: true),
        Form(
          key: _form,
          child: Column(children: [
            TextFormField(
              key: const ValueKey('change_phone_new'),
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Số điện thoại mới',
                hintText: '09xxxxxxxx',
                prefixIcon: Icon(Icons.phone_iphone),
              ),
              validator: phoneRule,
            ),
            const SizedBox(height: 12),
            _PasswordField(
              fieldKey: const ValueKey('change_phone_pw'),
              controller: _pw,
              label: 'Mật khẩu',
              autofill: const [AutofillHints.password],
            ),
          ]),
        ),
        const SizedBox(height: 18),
        BusyButton(label: 'Lưu số điện thoại', onPressed: _submit),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Quyền với dữ liệu: tải bản sao và xóa tài khoản
// ---------------------------------------------------------------------------

/// Tải bản sao dữ liệu: hỏi xác nhận, tải tệp JSON từ máy chủ rồi mở bảng chia sẻ của hệ điều hành
/// để người dùng lưu vào Tệp/Drive hoặc gửi đi.
Future<void> exportMyDataFlow(BuildContext context) async {
  final ok = await confirm(
    context,
    'Tải bản sao dữ liệu?',
    'Ứng dụng sẽ tạo tệp JSON chứa toàn bộ dữ liệu tài khoản của bạn (hồ sơ, ví, giao dịch, ngân sách, cảnh báo, '
        'gợi ý AI, lịch sử đồng ý). Tệp không gồm mật khẩu, mã PIN và ảnh hóa đơn. '
        'Đây là dữ liệu tài chính cá nhân, hãy lưu ở nơi an toàn.',
    ok: 'Tải xuống',
  );
  if (!ok || !context.mounted) return;
  final session = context.read<Session>();
  final box = context.findRenderObject() as RenderBox?;
  final origin = box == null ? null : box.localToGlobal(Offset.zero) & box.size;
  try {
    showInfo(context, 'Đang tạo bản sao dữ liệu...');
    final bytes = await session.exportMyData();
    final date = DateTime.now();
    final name = 'smartspend-du-lieu-${date.year}${date.month.toString().padLeft(2, '0')}'
        '${date.day.toString().padLeft(2, '0')}.json';
    XFile file;
    if (kIsWeb) {
      file = XFile.fromData(bytes, name: name, mimeType: 'application/json');
    } else {
      // Thư mục tạm riêng của ứng dụng; xóa bản xuất cũ trước khi ghi bản mới.
      final dir = Directory('${(await getTemporaryDirectory()).path}/export');
      if (await dir.exists()) await dir.delete(recursive: true);
      await dir.create(recursive: true);
      final f = File('${dir.path}/$name');
      await f.writeAsBytes(bytes, flush: true);
      file = XFile(f.path, mimeType: 'application/json', name: name);
    }
    await SharePlus.instance.share(ShareParams(
      files: [file],
      subject: 'Bản sao dữ liệu SmartSpend',
      sharePositionOrigin: origin,
    ));
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

/// Xóa tài khoản: cảnh báo rõ hậu quả, bắt tích xác nhận và nhập mật khẩu.
class DeleteAccountScreen extends StatefulWidget {
  const DeleteAccountScreen({super.key});
  @override
  State<DeleteAccountScreen> createState() => _DeleteAccountScreenState();
}

class _DeleteAccountScreenState extends State<DeleteAccountScreen> {
  final _form = GlobalKey<FormState>();
  final _pw = TextEditingController();
  bool _understood = false;
  String? _error;

  @override
  void dispose() {
    _pw.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    if (!_understood) {
      setState(() => _error = 'Vui lòng tích xác nhận bạn hiểu thao tác này không thể hoàn tác');
      return;
    }
    if (!await confirm(context, 'Xóa vĩnh viễn tài khoản?',
        'Toàn bộ dữ liệu sẽ bị xóa ngay và không thể khôi phục.', ok: 'Xóa tài khoản', danger: true)) {
      return;
    }
    if (!mounted) return;
    setState(() => _error = null);
    try {
      await context.read<Session>().deleteAccount(_pw.text);
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      if (mounted) setState(() => _error = _errText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final danger = context.expenseColor;
    Widget item(String t) => Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.remove_circle_outline, size: 18, color: danger),
            const SizedBox(width: 8),
            Expanded(child: Text(t, style: const TextStyle(fontSize: 13.5))),
          ]),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('Xóa tài khoản')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Icon(Icons.delete_forever_outlined, size: 42, color: danger),
                const SizedBox(height: 12),
                Text('Xóa vĩnh viễn tài khoản', style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: danger.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Những gì sẽ bị xóa ngay trên máy chủ:', style: TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 8),
                    item('Hồ sơ, email, số điện thoại, mật khẩu và mã PIN'),
                    item('Toàn bộ ví, danh mục, giao dịch, chuyển tiền, ngân sách và cảnh báo'),
                    item('Ảnh hóa đơn đính kèm, gợi ý AI và lịch sử đồng ý'),
                    item('Mọi phiên đăng nhập trên các thiết bị'),
                    const SizedBox(height: 4),
                    Text('Không thể khôi phục. Nếu cần giữ lại dữ liệu, hãy "Tải bản sao dữ liệu" trước.',
                        style: TextStyle(color: context.muted, fontSize: 13)),
                  ]),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('Tải bản sao dữ liệu trước'),
                  onPressed: () => exportMyDataFlow(context),
                ),
                const SizedBox(height: 8),
                if (_error != null) _Note(_error!, error: true),
                CheckboxListTile(
                  key: const ValueKey('delete_account_ack'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _understood,
                  onChanged: (v) => setState(() => _understood = v ?? false),
                  title: const Text('Tôi hiểu thao tác này xóa vĩnh viễn dữ liệu và không thể hoàn tác'),
                ),
                const SizedBox(height: 8),
                Form(
                  key: _form,
                  child: _PasswordField(
                    fieldKey: const ValueKey('delete_account_pw'),
                    controller: _pw,
                    label: 'Mật khẩu',
                    autofill: const [AutofillHints.password],
                  ),
                ),
                const SizedBox(height: 18),
                FilledButton.icon(
                  key: const ValueKey('delete_account_btn'),
                  style: FilledButton.styleFrom(backgroundColor: danger),
                  icon: const Icon(Icons.delete_forever_outlined),
                  label: const Text('Xóa tài khoản'),
                  onPressed: _submit,
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
