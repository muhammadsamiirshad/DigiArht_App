import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/widgets.dart';
import 'onboarding.dart';

/// FR-01: accepts 03xx..., 3xx... or +923xx...
String? normalisePkPhone(String input) {
  final d = input.replaceAll(RegExp(r'[^0-9+]'), '');
  final m = RegExp(r'^(?:\+92|0092|92|0)?(3\d{9})$').firstMatch(d);
  return m == null ? null : '+92${m.group(1)}';
}

bool validEmail(String v) => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v.trim());

/// Screen 03 (+ email): sign in or sign up with a mobile number and a one-time code (FR-01), or with an email
/// and password (Supabase built-in email). [newAccountRole] is the role picked on screen 02 for a new account.
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key, this.newAccountRole});
  final UserRole? newAccountRole;
  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _password2 = TextEditingController();
  late bool _signUp = widget.newAccountRole != null;
  bool _showPassword = false;
  bool _busy = false;

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _rememberRole() {
    if (widget.newAccountRole != null) ref.read(pendingRoleProvider.notifier).state = widget.newAccountRole;
  }

  Future<void> _sendCode() async {
    final phone = normalisePkPhone(_phone.text);
    if (phone == null) return showInfo(context, context.tr('phone_invalid'));
    setState(() => _busy = true);
    try {
      await ref.read(repoProvider).sendPhoneCode(phone);
      if (!mounted) return;
      _rememberRole();
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => OtpScreen(phone: phone)));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _emailGo() async {
    final email = _email.text.trim();
    if (!validEmail(email)) return showInfo(context, context.tr('email_invalid'));
    if (_password.text.length < 8) return showInfo(context, context.tr('password_short'));
    if (_signUp && _password.text != _password2.text) return showInfo(context, context.tr('password_mismatch'));
    setState(() => _busy = true);
    final repo = ref.read(repoProvider);
    try {
      _rememberRole();
      if (_signUp) {
        final ready = await repo.signUpEmail(email, _password.text);
        if (!mounted) return;
        if (!ready) {
          Navigator.of(context).push(MaterialPageRoute(builder: (_) => EmailSentScreen(email: email)));
          return;
        }
      } else {
        await repo.signInEmail(email, _password.text);
      }
      if (!mounted) return;
      ref.invalidate(profileProvider);
      Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Scaffold(
      appBar: AppBar(actions: const [LanguageButton()]),
      body: ListView(padding: const EdgeInsets.fromLTRB(24, 0, 24, 24), children: [
        if (widget.newAccountRole != null) ...[
          StepBar(step: 2, of: 3),
          const SizedBox(height: 20),
        ],
        Text(context.tr(widget.newAccountRole != null ? 'create_your_account' : 'welcome_back'),
            style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 8),
        Text(context.tr('sign_in_sub'), style: TextStyle(color: c.textSecondary, height: 1.4)),
        const SizedBox(height: 20),
        Container(
          decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.border)),
          child: TabBar(
            controller: _tabs,
            indicatorSize: TabBarIndicatorSize.tab,
            indicator: BoxDecoration(color: c.primary, borderRadius: BorderRadius.circular(11)),
            labelColor: Colors.white,
            dividerColor: Colors.transparent,
            tabs: [
              Tab(icon: const Icon(Icons.phone_android, size: 20), text: context.tr('phone')),
              Tab(icon: const Icon(Icons.alternate_email, size: 20), text: context.tr('email')),
            ],
          ),
        ),
        const SizedBox(height: 24),
        AnimatedBuilder(
          animation: _tabs,
          builder: (context, _) => _tabs.index == 0 ? _phoneForm(context) : _emailForm(context),
        ),
      ]),
    );
  }

  Widget _phoneForm(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(context.tr('phone_prompt'), style: TextStyle(color: context.c.textSecondary)),
        const SizedBox(height: 12),
        Directionality(
          textDirection: TextDirection.ltr,
          child: TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            style: const TextStyle(fontSize: 20, letterSpacing: 1),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')), LengthLimitingTextInputFormatter(16)],
            decoration: InputDecoration(
              hintText: '300 1234567',
              prefixIcon: Padding(
                padding: const EdgeInsets.only(left: 16, right: 8),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Text('🇵🇰  +92', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                  const SizedBox(width: 8),
                  Container(width: 1, height: 24, color: context.c.border),
                ]),
              ),
            ),
            onSubmitted: (_) => _sendCode(),
          ),
        ),
        const SizedBox(height: 24),
        FilledButton(onPressed: _busy ? null : _sendCode, child: _busy ? const _Spin() : Text(context.tr('send_code'))),
        const SizedBox(height: 16),
        Row(children: [
          Icon(Icons.lock_outline, size: 16, color: context.c.textMuted),
          const SizedBox(width: 6),
          Expanded(child: Text(context.tr('otp_privacy'), style: TextStyle(color: context.c.textMuted, fontSize: 12))),
        ]),
      ]);

  Widget _emailForm(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SegmentedButton<bool>(
          segments: [
            ButtonSegment(value: false, label: Text(context.tr('sign_in'))),
            ButtonSegment(value: true, label: Text(context.tr('sign_up'))),
          ],
          selected: {_signUp},
          onSelectionChanged: (s) => setState(() => _signUp = s.first),
          showSelectedIcon: false,
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(labelText: context.tr('email'), prefixIcon: const Icon(Icons.mail_outline)),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _password,
          obscureText: !_showPassword,
          textDirection: TextDirection.ltr,
          autofillHints: [_signUp ? AutofillHints.newPassword : AutofillHints.password],
          decoration: InputDecoration(
            labelText: context.tr('password'),
            helperText: _signUp ? context.tr('password_rule') : null,
            prefixIcon: const Icon(Icons.lock_outline),
            suffixIcon: IconButton(
              onPressed: () => setState(() => _showPassword = !_showPassword),
              icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility),
            ),
          ),
        ),
        if (_signUp) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _password2,
            obscureText: !_showPassword,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(labelText: context.tr('password_again'), prefixIcon: const Icon(Icons.lock_outline)),
          ),
        ],
        const SizedBox(height: 24),
        FilledButton(
          onPressed: _busy ? null : _emailGo,
          child: _busy ? const _Spin() : Text(context.tr(_signUp ? 'sign_up' : 'sign_in')),
        ),
        if (!_signUp)
          TextButton(
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => ResetPasswordScreen(email: _email.text.trim()))),
            child: Text(context.tr('forgot_password')),
          ),
      ]);
}

class _Spin extends StatelessWidget {
  const _Spin();
  @override
  Widget build(BuildContext context) =>
      const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white));
}

/// Screen 04: six boxes, resend after 60 s.
class OtpScreen extends ConsumerStatefulWidget {
  const OtpScreen({super.key, required this.phone});
  final String phone;
  @override
  ConsumerState<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends ConsumerState<OtpScreen> {
  final _c = TextEditingController();
  final _focus = FocusNode();
  bool _busy = false;
  int _wait = 60;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _startTimer();
  }

  void _startTimer() {
    _timer?.cancel();
    setState(() => _wait = 60);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _wait--);
      if (_wait <= 0) t.cancel();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    if (_c.text.trim().length < 6 || _busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(repoProvider).verifyPhoneCode(widget.phone, _c.text.trim());
      if (!mounted) return;
      ref.invalidate(profileProvider);
      Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      if (mounted) {
        showError(context, e);
        _c.clear();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resend() async {
    try {
      await ref.read(repoProvider).sendPhoneCode(widget.phone);
      if (!mounted) return;
      showInfo(context, context.tr('code_sent'));
      _startTimer();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Scaffold(
      appBar: AppBar(actions: const [LanguageButton()]),
      body: ListView(padding: const EdgeInsets.fromLTRB(24, 0, 24, 24), children: [
        IconCircle(icon: Icons.sms_outlined, color: c.primary, size: 64),
        const SizedBox(height: 20),
        Text(context.tr('enter_code'), style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 8),
        Text(context.tr('code_sent_to', {'phone': widget.phone}), style: TextStyle(color: c.textSecondary)),
        const SizedBox(height: 28),
        // six boxes over one hidden field (paste and SMS autofill still work)
        GestureDetector(
          onTap: () => _focus.requestFocus(),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Stack(children: [
              Opacity(
                opacity: 0,
                child: TextField(
                  controller: _c,
                  focusNode: _focus,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  autofillHints: const [AutofillHints.oneTimeCode],
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                  onChanged: (v) {
                    setState(() {});
                    if (v.length == 6) _verify();
                  },
                ),
              ),
              Row(children: [
                for (var i = 0; i < 6; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: AspectRatio(
                      aspectRatio: 0.85,
                      child: Container(
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: c.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                              color: i == _c.text.length ? c.primary : c.border, width: i == _c.text.length ? 2 : 1),
                        ),
                        child: Text(i < _c.text.length ? _c.text[i] : '',
                            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ),
                ],
              ]),
            ]),
          ),
        ),
        const SizedBox(height: 28),
        FilledButton(onPressed: _busy ? null : _verify, child: _busy ? const _Spin() : Text(context.tr('verify'))),
        const SizedBox(height: 8),
        Center(
          child: _wait > 0
              ? Text(context.tr('resend_in', {'s': _wait}), style: TextStyle(color: c.textMuted))
              : TextButton(onPressed: _resend, child: Text(context.tr('resend_code'))),
        ),
      ]),
    );
  }
}

/// After an email sign-up when the Supabase project asks users to confirm their email first.
class EmailSentScreen extends ConsumerWidget {
  const EmailSentScreen({super.key, required this.email});
  final String email;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
        appBar: AppBar(),
        body: EmptyView(
          icon: Icons.mark_email_unread_outlined,
          title: context.tr('check_email_title'),
          text: context.tr('check_email_body', {'email': email}),
          action: context.tr('i_confirmed_sign_in'),
          onAction: () => Navigator.of(context).pop(),
        ),
        bottomNavigationBar: BottomActions(children: [
          TextButton(
            onPressed: () async {
              try {
                await ref.read(repoProvider).resendSignupEmail(email);
                if (context.mounted) showInfo(context, context.tr('email_resent'));
              } catch (e) {
                if (context.mounted) showError(context, e);
              }
            },
            child: Text(context.tr('resend_email')),
          ),
        ]),
      );
}

/// Forgot password: a 6-digit code by email, then a new password.
class ResetPasswordScreen extends ConsumerStatefulWidget {
  const ResetPasswordScreen({super.key, this.email = ''});
  final String email;
  @override
  ConsumerState<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends ConsumerState<ResetPasswordScreen> {
  late final _email = TextEditingController(text: widget.email);
  final _code = TextEditingController();
  final _password = TextEditingController();
  bool _sent = false;
  bool _busy = false;

  Future<void> _run(Future<void> Function() f) async {
    setState(() => _busy = true);
    try {
      await f();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.tr('forgot_password'))),
        body: ListView(padding: const EdgeInsets.all(24), children: [
          TextField(
            controller: _email,
            enabled: !_sent,
            keyboardType: TextInputType.emailAddress,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(labelText: context.tr('email'), prefixIcon: const Icon(Icons.mail_outline)),
          ),
          const SizedBox(height: 16),
          if (!_sent)
            FilledButton(
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                        if (!validEmail(_email.text)) return showInfo(context, context.tr('email_invalid'));
                        await ref.read(repoProvider).sendPasswordResetCode(_email.text);
                        if (mounted) setState(() => _sent = true);
                      }),
              child: Text(context.tr('send_code')),
            )
          else ...[
            Text(context.tr('reset_code_sent'), style: TextStyle(color: context.c.textSecondary)),
            const SizedBox(height: 12),
            TextField(
              controller: _code,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)],
              decoration: InputDecoration(labelText: context.tr('code'), prefixIcon: const Icon(Icons.pin_outlined)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              obscureText: true,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(
                  labelText: context.tr('new_password'),
                  helperText: context.tr('password_rule'),
                  prefixIcon: const Icon(Icons.lock_outline)),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                        if (_password.text.length < 8) return showInfo(context, context.tr('password_short'));
                        await ref.read(repoProvider).resetPasswordWithCode(_email.text, _code.text, _password.text);
                        if (!mounted) return;
                        showSuccess(context, context.tr('password_changed'));
                        ref.invalidate(profileProvider);
                        Navigator.of(context).popUntil((r) => r.isFirst);
                      }),
              child: Text(context.tr('save_password')),
            ),
          ],
        ]),
      );
}
