import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../agent/agent_shell.dart';
import '../common/widgets.dart';
import '../farmer/farmer_shell.dart';
import '../profile/help_screen.dart';
import 'onboarding.dart';
import 'splash_screen.dart';

/// Decides the first screen: splash -> sign in -> onboarding -> farmer or agent workspace (FR-02).
/// Blocks a suspended account (FR-30, screen 49) and an app older than min_app_version (screen 48).
class AuthGate extends ConsumerWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(currentUserIdProvider);
    final session = ref.watch(supabaseProvider).auth.currentSession;
    if (session == null) return const SplashScreen();

    final cfg = ref.watch(appConfigProvider).valueOrNull;
    final version = ref.watch(appVersionProvider).valueOrNull;
    if (cfg != null && version != null && compareVersions(version, '${cfg['min_app_version'] ?? '0.0.0'}') < 0) {
      return ForceUpdateScreen(current: version, minVersion: '${cfg['min_app_version']}', apkUrl: '${cfg['apk_url'] ?? ''}');
    }

    return ref.watch(profileProvider).when(
          skipLoadingOnReload: true,                       // a refresh never replaces the whole app
          skipLoadingOnRefresh: true,
          loading: () => const _Booting(),
          error: (e, _) => Scaffold(body: ErrorView(error: e, onRetry: () => ref.invalidate(profileProvider))),
          data: (p) {
            if (p == null) return const OnboardingScreen();
            if (p.isSuspended) return SuspendedScreen(profile: p);
            return switch (p.role) {
              UserRole.farmer => const FarmerShell(),
              UserRole.agent => const AgentShell(),
              UserRole.admin => const AdminInfoScreen(),
            };
          },
        );
  }
}

class _Booting extends StatelessWidget {
  const _Booting();
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(color: context.c.primary, borderRadius: BorderRadius.circular(22)),
              child: const Icon(Icons.grass, color: Colors.white, size: 40),
            ),
            const SizedBox(height: 24),
            const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3)),
          ]),
        ),
      );
}

/// Screen 49 (FR-30): a suspended account cannot use the app until the suspension ends.
class SuspendedScreen extends ConsumerWidget {
  const SuspendedScreen({super.key, required this.profile});
  final Profile profile;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final permanent = profile.suspendedUntil != null && profile.suspendedUntil!.year >= 9000;
    return Scaffold(
      appBar: AppBar(automaticallyImplyLeading: false, actions: const [LanguageButton()]),
      body: ListView(padding: const EdgeInsets.all(24), children: [
        Center(child: IconCircle(icon: Icons.block, color: c.danger, size: 96)),
        const SizedBox(height: 20),
        Text(context.tr('account_suspended'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        Text(context.tr('suspended_body'), textAlign: TextAlign.center, style: TextStyle(color: c.textSecondary)),
        const SizedBox(height: 24),
        AppCard(
          borderColor: c.danger.withValues(alpha: .4),
          child: Column(children: [
            KeyValue(context.tr('account'), profile.fullName),
            KeyValue(context.tr('until'),
                permanent ? context.tr('until_further_notice') : dateTimeText(profile.suspendedUntil!), valueColor: c.danger),
            if ((profile.suspendedReason ?? '').isNotEmpty) KeyValue(context.tr('report_reason'), profile.suspendedReason!),
          ]),
        ),
        const SizedBox(height: 16),
        InfoBanner(text: context.tr('suspended_data_safe'), icon: Icons.verified_user_outlined, color: c.success),
      ]),
      bottomNavigationBar: BottomActions(children: [
        FilledButton.icon(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HelpScreen())),
          icon: const Icon(Icons.support_agent),
          label: Text(context.tr('contact_support')),
        ),
        OutlinedButton(onPressed: () => ref.read(repoProvider).signOut(), child: Text(context.tr('sign_out'))),
      ]),
    );
  }
}

/// Screen 48: this app is older than the oldest version the project still allows (app_settings.min_app_version).
class ForceUpdateScreen extends StatelessWidget {
  const ForceUpdateScreen({super.key, required this.current, required this.minVersion, required this.apkUrl});
  final String current;
  final String minVersion;
  final String apkUrl;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Scaffold(
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(24), children: [
          const SizedBox(height: 24),
          Center(child: IconCircle(icon: Icons.system_update, color: c.primary, size: 96)),
          const SizedBox(height: 20),
          Text(context.tr('update_required'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          Text(context.tr('update_body'), textAlign: TextAlign.center, style: TextStyle(color: c.textSecondary, height: 1.4)),
          const SizedBox(height: 24),
          Row(children: [
            Expanded(child: StatTile(value: current, label: context.tr('current_version'), color: c.textSecondary)),
            const SizedBox(width: 12),
            Expanded(child: StatTile(value: minVersion, label: context.tr('required_version'), color: c.success)),
          ]),
          const SizedBox(height: 16),
          InfoBanner(text: context.tr('update_data_safe'), icon: Icons.verified_user_outlined, color: c.success),
        ]),
      ),
      bottomNavigationBar: BottomActions(children: [
        FilledButton.icon(
          onPressed: apkUrl.isEmpty
              ? null
              : () => launchUrl(Uri.parse(apkUrl), mode: LaunchMode.externalApplication),
          icon: const Icon(Icons.download),
          label: Text(context.tr('download_update')),
        ),
        if (apkUrl.isEmpty) Text(context.tr('ask_team_for_update'), textAlign: TextAlign.center),
      ]),
    );
  }
}

class AdminInfoScreen extends ConsumerWidget {
  const AdminInfoScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
        body: EmptyView(icon: Icons.admin_panel_settings, text: context.tr('admin_use_console')),
        bottomNavigationBar: BottomActions(children: [
          OutlinedButton(onPressed: () => ref.read(repoProvider).signOut(), child: Text(context.tr('sign_out'))),
        ]),
      );
}

/// Screen 44: a strip on top of every screen while the phone is offline.
class OfflineBanner extends ConsumerWidget {
  const OfflineBanner({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final online = ref.watch(onlineProvider).valueOrNull ?? true;
    return AnimatedSize(
      duration: const Duration(milliseconds: 250),
      child: online
          ? const SizedBox(width: double.infinity)
          : Material(
              color: context.c.warning,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Row(children: [
                    const Icon(Icons.wifi_off, color: Colors.black87, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(context.tr('offline_banner'),
                          style: const TextStyle(color: Colors.black87, fontWeight: FontWeight.w600, fontSize: 13)),
                    ),
                  ]),
                ),
              ),
            ),
    );
  }
}
