import 'package:android_id/android_id.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/districts.dart';
import '../../core/push.dart';
import '../../core/theme.dart';
import '../../core/validators.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/district_picker.dart';
import '../common/widgets.dart';

/// The role picked on screen 02 before signing up; used once the sign-in succeeds.
final pendingRoleProvider = StateProvider<UserRole?>((ref) => null);

/// Screen 02: Farmer or Commission agent (FR-02: one role, chosen once).
class RoleSelectScreen extends StatefulWidget {
  const RoleSelectScreen({super.key, required this.onPicked, this.showBack = true, this.onSignOut});
  final void Function(BuildContext context, UserRole role) onPicked;
  final bool showBack;
  /// shown after sign-in: leave this account and sign in with another number or email
  final VoidCallback? onSignOut;
  @override
  State<RoleSelectScreen> createState() => _RoleSelectScreenState();
}

class _RoleSelectScreenState extends State<RoleSelectScreen> {
  UserRole? _role;

  Widget _card(UserRole r, IconData icon, String title, String sub, List<String> points) {
    final c = context.c;
    final on = _role == r;
    return AppCard(
      margin: const EdgeInsets.only(bottom: 14),
      borderColor: on ? c.primary : null,
      color: on ? c.primaryMuted.withValues(alpha: 0.35) : null,
      onTap: () => setState(() => _role = r),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        IconCircle(icon: icon, color: on ? c.primary : c.textSecondary, size: 52),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(sub, style: TextStyle(color: c.textSecondary)),
            const SizedBox(height: 8),
            for (final p in points)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Row(children: [
                  Icon(Icons.check, size: 16, color: c.success),
                  const SizedBox(width: 6),
                  Expanded(child: Text(p, style: const TextStyle(fontSize: 13))),
                ]),
              ),
          ]),
        ),
        Icon(on ? Icons.radio_button_checked : Icons.radio_button_off, color: on ? c.primary : c.textMuted),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: widget.showBack,
          leading: widget.onSignOut == null
              ? null
              : IconButton(
                  tooltip: context.tr('use_another_account'),
                  onPressed: widget.onSignOut,
                  icon: const Icon(Icons.arrow_back),
                ),
          actions: const [LanguageButton()],
        ),
        body: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
          StepBar(step: 1, of: 3),
          const SizedBox(height: 20),
          Text(context.tr('who_are_you'), style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 6),
          Text(context.tr('role_once'), style: TextStyle(color: context.c.textSecondary)),
          const SizedBox(height: 20),
          _card(UserRole.farmer, Icons.agriculture, context.tr('farmer'), context.tr('farmer_sub'),
              [context.tr('farmer_point_1'), context.tr('farmer_point_2'), context.tr('farmer_point_3')]),
          _card(UserRole.agent, Icons.storefront, context.tr('agent'), context.tr('agent_sub'),
              [context.tr('agent_point_1'), context.tr('agent_point_2'), context.tr('agent_point_3')]),
        ]),
        bottomNavigationBar: BottomActions(children: [
          FilledButton(
            onPressed: _role == null ? null : () => widget.onPicked(context, _role!),
            child: Text(context.tr('continue')),
          ),
          if (widget.onSignOut != null)
            TextButton.icon(
              onPressed: widget.onSignOut,
              icon: const Icon(Icons.swap_horiz),
              label: Text(context.tr('use_another_account')),
            ),
        ]),
      );
}

/// After the first sign-in: role (if not picked yet), name and district (and a contact number for an email
/// account), then screen 05: this phone is bound to the account (FR-04).
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});
  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  late UserRole? _role = ref.read(pendingRoleProvider);
  final _name = TextEditingController();
  String? _district;
  final _contact = TextEditingController();
  bool _detailsDone = false;
  bool _busy = false;
  String? _deviceModel;
  String? _deviceId;

  bool get _emailUser => (ref.read(supabaseProvider).auth.currentUser?.phone ?? '').isEmpty;

  @override
  void initState() {
    super.initState();
    _readDevice();
  }

  Future<void> _readDevice() async {
    if (kIsWeb) return;
    try {
      final a = await DeviceInfoPlugin().androidInfo;
      final id = await const AndroidId().getId();
      if (mounted) {
        setState(() {
          _deviceModel = '${a.manufacturer} ${a.model}'.trim();
          _deviceId = id;
        });
      }
    } catch (_) {}
  }

  void _details() {
    final name = Validators.personName(_name.text);
    if (name == null) return showInfo(context, context.tr('name_invalid'));
    if (!Districts.isValid(_district)) return showInfo(context, context.tr('pick_district'));
    if (_emailUser && normalisePkPhone(_contact.text) == null) return showInfo(context, context.tr('phone_invalid'));
    _name.text = name;
    setState(() => _detailsDone = true);
  }

  Future<void> _bind() async {
    setState(() => _busy = true);
    try {
      await ref.read(repoProvider).createProfile(
            role: _role!,
            name: _name.text,
            district: _district,
            language: ref.read(localeProvider).languageCode,
            deviceId: _deviceId,
            contactPhone: _emailUser ? normalisePkPhone(_contact.text) : null,
          );
      ref.read(pendingRoleProvider.notifier).state = null;
      ref.invalidate(profileProvider);
      await Push.registerToken(ref.read(supabaseProvider));
    } catch (e) {
      if (!mounted) return;
      if ('$e'.contains('DEVICE_ALREADY_USED') || ('$e'.contains('duplicate key') && '$e'.contains('device_id'))) {
        await _phoneTaken();
      } else {
        showError(context, e);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// FR-04: this phone already holds another DigiArht account.
  Future<void> _phoneTaken() async {
    final leave = await showModalBottomSheet<bool>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              IconCircle(icon: Icons.phonelink_lock, color: ctx.c.warning, size: 52),
              const SizedBox(width: 14),
              Expanded(child: Text(ctx.tr('phone_taken_title'), style: Theme.of(ctx).textTheme.titleLarge)),
            ]),
            const SizedBox(height: 12),
            Text(ctx.tr('phone_taken_body'), style: TextStyle(color: ctx.c.textSecondary, height: 1.4)),
            const SizedBox(height: 20),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.tr('use_another_account'))),
            const SizedBox(height: 8),
            OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('cancel'))),
          ]),
        ),
      ),
    );
    if (leave == true) await _leave();
  }

  @override
  Widget build(BuildContext context) {
    if (_role == null) {
      return RoleSelectScreen(
        showBack: false,
        onPicked: (_, r) => setState(() => _role = r),
        onSignOut: _leave,
      );
    }
    return _detailsDone ? _bindingView(context) : _detailsView(context);
  }

  /// Back to the splash screen to sign in with another number or email (nothing is saved yet).
  Future<void> _leave() async {
    ref.read(pendingRoleProvider.notifier).state = null;
    await ref.read(repoProvider).signOut();
  }

  Widget _signOutButton() => IconButton(
        tooltip: context.tr('use_another_account'),
        onPressed: _leave,
        icon: const Icon(Icons.logout),
      );

  Widget _detailsView(BuildContext context) => Scaffold(
        appBar: AppBar(
          leading: IconButton(onPressed: () => setState(() => _role = null), icon: const Icon(Icons.arrow_back)),
          actions: [const LanguageButton(), _signOutButton()],
        ),
        body: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
          StepBar(step: 3, of: 3),
          const SizedBox(height: 20),
          Text(context.tr('your_details'), style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 6),
          Row(children: [
            Text(context.tr('signing_up_as'), style: TextStyle(color: context.c.textSecondary)),
            const SizedBox(width: 6),
            StatusPill(context.tr(_role == UserRole.farmer ? 'farmer' : 'agent'), color: context.c.primary),
          ]),
          const SizedBox(height: 20),
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            inputFormatters: Validators.nameInput,
            decoration: InputDecoration(labelText: context.tr('full_name'), prefixIcon: const Icon(Icons.person_outline)),
          ),
          const SizedBox(height: 4),
          DistrictField(value: _district, onChanged: (d) => setState(() => _district = d)),
          if (_emailUser) ...[
            const SizedBox(height: 12),
            Directionality(
              textDirection: TextDirection.ltr,
              child: TextField(
                controller: _contact,
                keyboardType: TextInputType.phone,
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')), LengthLimitingTextInputFormatter(16)],
                decoration: InputDecoration(
                  labelText: context.tr('contact_number'),
                  hintText: '03XX XXXXXXX',
                  helperText: context.tr('contact_number_help'),
                  helperMaxLines: 2,
                  prefixIcon: const Icon(Icons.phone_outlined),
                ),
              ),
            ),
          ],
        ]),
        bottomNavigationBar: BottomActions(children: [
          FilledButton(onPressed: _details, child: Text(context.tr('continue'))),
        ]),
      );

  Widget _bindingView(BuildContext context) {
    final c = context.c;
    final shortId = _deviceId == null
        ? '-'
        : (_deviceId!.length > 8 ? '${_deviceId!.substring(0, 4)}····${_deviceId!.substring(_deviceId!.length - 4)}' : _deviceId!);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(onPressed: () => setState(() => _detailsDone = false), icon: const Icon(Icons.arrow_back)),
        actions: const [LanguageButton()],
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
        Center(child: IconCircle(icon: Icons.phonelink_lock, color: c.primary, size: 96)),
        const SizedBox(height: 20),
        Text(context.tr('bind_title'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        Text(context.tr('bind_body'), textAlign: TextAlign.center, style: TextStyle(color: c.textSecondary, height: 1.4)),
        const SizedBox(height: 24),
        AppCard(
          child: Column(children: [
            KeyValue(context.tr('device'), _deviceModel ?? '-'),
            KeyValue(context.tr('device_id'), shortId),
            KeyValue(context.tr('account'), _name.text.trim()),
            KeyValue(context.tr('role'), context.tr(_role == UserRole.farmer ? 'farmer' : 'agent')),
          ]),
        ),
        const SizedBox(height: 16),
        InfoBanner(text: context.tr('bind_rule'), icon: Icons.shield_outlined, color: c.warning),
      ]),
      bottomNavigationBar: BottomActions(children: [
        FilledButton.icon(
          onPressed: _busy ? null : _bind,
          icon: const Icon(Icons.fingerprint),
          label: Text(context.tr('bind_and_continue')),
        ),
      ]),
    );
  }
}
