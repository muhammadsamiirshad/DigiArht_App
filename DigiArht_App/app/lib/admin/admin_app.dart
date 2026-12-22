import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/theme.dart';
import 'admin_api.dart';
import 'admin_pages.dart';

SupabaseClient get sb => Supabase.instance.client;

/// Administrator console: UC-13 verify agents, UC-14 manage accounts, market data (FR-33),
/// rules (NFR-10) and the append-only action log (SEC-11). English only: administrators are DigiArht staff.
class AdminApp extends StatelessWidget {
  const AdminApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'DigiArht Admin',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        home: const _Gate(),
      );
}

class _Gate extends StatefulWidget {
  const _Gate();
  @override
  State<_Gate> createState() => _GateState();
}

class _GateState extends State<_Gate> {
  StreamSubscription<AuthState>? _sub;
  bool? _isAdmin;

  @override
  void initState() {
    super.initState();
    _sub = sb.auth.onAuthStateChange.listen((_) => _check());
    _check();
  }

  Future<void> _check() async {
    if (sb.auth.currentSession == null) {
      if (mounted) setState(() => _isAdmin = null);
      return;
    }
    try {
      final r = await sb.rpc('is_admin');
      if (mounted) setState(() => _isAdmin = r == true);
    } catch (_) {
      if (mounted) setState(() => _isAdmin = false);
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (sb.auth.currentSession == null) return const _SignIn();
    if (_isAdmin == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_isAdmin == false) {
      return Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.lock_outline, size: 48),
            const SizedBox(height: 12),
            const Text('This account is not an administrator.'),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: () => sb.auth.signOut(), child: const Text('Sign out')),
          ]),
        ),
      );
    }
    return const AdminShell();
  }
}

/// 03XX XXXXXXX -> +923XXXXXXXXX (same rule as the mobile app).
String? pkPhone(String input) {
  var d = input.replaceAll(RegExp(r'[^0-9+]'), '');
  if (d.startsWith('+92')) d = d.substring(3);
  if (d.startsWith('0092')) d = d.substring(4);
  if (d.startsWith('0')) d = d.substring(1);
  return RegExp(r'^3[0-9]{9}$').hasMatch(d) ? '+92$d' : null;
}

class _SignIn extends StatefulWidget {
  const _SignIn();
  @override
  State<_SignIn> createState() => _SignInState();
}

class _SignInState extends State<_SignIn> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  String? _sentTo;
  String? _error;
  bool _busy = false;

  Future<void> _send() async {
    final p = pkPhone(_phone.text);
    if (p == null) return setState(() => _error = 'Enter a valid mobile number (03XX XXXXXXX).');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await sb.auth.signInWithOtp(phone: p);
      setState(() => _sentTo = p);
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _verify() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await sb.auth.verifyOTP(phone: _sentTo!, token: _code.text.trim(), type: OtpType.sms);
    } catch (e) {
      setState(() => _error = 'The code is wrong or has expired.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text('DigiArht administrator', style: Theme.of(context).textTheme.headlineSmall),
                  const SizedBox(height: 16),
                  if (_sentTo == null) ...[
                    TextField(controller: _phone, decoration: const InputDecoration(labelText: 'Mobile number'),
                        onSubmitted: (_) => _send()),
                    const SizedBox(height: 16),
                    FilledButton(onPressed: _busy ? null : _send, child: const Text('Send code')),
                  ] else ...[
                    Text('Code sent to $_sentTo'),
                    const SizedBox(height: 8),
                    TextField(controller: _code, decoration: const InputDecoration(labelText: '6-digit code'),
                        keyboardType: TextInputType.number, onSubmitted: (_) => _verify()),
                    const SizedBox(height: 16),
                    FilledButton(onPressed: _busy ? null : _verify, child: const Text('Sign in')),
                    TextButton(onPressed: () => setState(() => _sentTo = null), child: const Text('Change number')),
                  ],
                  if (_error != null) Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(_error!, style: const TextStyle(color: Colors.red)),
                  ),
                ]),
              ),
            ),
          ),
        ),
      );
}

class AdminShell extends StatefulWidget {
  const AdminShell({super.key});
  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  int _page = 0;
  final api = AdminApi(sb);

  static const _items = [
    (Icons.verified_user_outlined, 'Verifications'),
    (Icons.people_outline, 'Accounts'),
    (Icons.handshake_outlined, 'Deals'),
    (Icons.price_change_outlined, 'Market rate'),
    (Icons.tune, 'Settings'),
    (Icons.history, 'Action log'),
  ];

  @override
  Widget build(BuildContext context) {
    final page = switch (_page) {
      0 => VerificationsPage(api: api),
      1 => AccountsPage(api: api),
      2 => const DealsPage(),
      3 => MarketRatePage(api: api),
      4 => SettingsPage(api: api),
      _ => const ActionLogPage(),
    };
    return Scaffold(
      appBar: AppBar(
        title: Text('DigiArht Admin · ${_items[_page].$2}'),
        actions: [
          TextButton.icon(onPressed: () => sb.auth.signOut(), icon: const Icon(Icons.logout), label: const Text('Sign out')),
          const SizedBox(width: 8),
        ],
      ),
      body: Row(children: [
        NavigationRail(
          selectedIndex: _page,
          labelType: NavigationRailLabelType.all,
          onDestinationSelected: (i) => setState(() => _page = i),
          destinations: [
            for (final (icon, label) in _items) NavigationRailDestination(icon: Icon(icon), label: Text(label)),
          ],
        ),
        const VerticalDivider(width: 1),
        Expanded(child: page),
      ]),
    );
  }
}
