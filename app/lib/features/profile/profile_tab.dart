import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/push.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/district_picker.dart';
import '../common/widgets.dart';
import '../deals/deal_history_screen.dart';
import '../farmer/price_insights_screen.dart';
import '../kyc/kyc_screens.dart';
import 'help_screen.dart';
import 'notification_settings_screen.dart';
import 'settings_screen.dart';

/// Screens 24 (agent) and 39 (farmer): who I am, my record, and the way to everything else.
class ProfileTab extends ConsumerWidget {
  const ProfileTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final p = ref.watch(profileProvider).valueOrNull;
    if (p == null) return const Scaffold(body: SkeletonList(count: 3));
    final isAgent = p.role == UserRole.agent;
    final kyc = isAgent ? ref.watch(kycProvider).valueOrNull : null;
    final deals = ref.watch(myDealsProvider).valueOrNull ?? const <Deal>[];
    final openDeals = deals.where((d) => d.isOpen).length;

    void push(Widget w) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => w));

    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('profile')),
        actions: [
          IconButton(onPressed: () => push(const SettingsScreen()), icon: const Icon(Icons.settings_outlined)),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(profileProvider);
          ref.invalidate(myDealsProvider);
          ref.invalidate(kycProvider);
          ref.invalidate(myBidsProvider);
          ref.invalidate(myListingsProvider);
        },
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
          AppCard(
            child: Row(children: [
              Avatar(name: p.fullName, size: 64, verified: isAgent && p.verified),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(p.fullName, style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 2),
                  Text(
                    isAgent
                        ? [p.businessName, p.marketName].whereType<String>().join(' · ')
                        : (p.district == null ? context.tr('farmer') : districtLabel(context, p.district)),
                    style: TextStyle(color: c.textSecondary),
                  ),
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, runSpacing: 6, children: [
                    if (isAgent)
                      StatusPill(context.tr(p.verified ? 'verified' : 'not_verified'),
                          color: p.verified ? c.success : c.warning, icon: p.verified ? Icons.verified : Icons.hourglass_top),
                    if (!isAgent) StatusPill(context.tr('farmer'), color: c.primary, icon: Icons.agriculture),
                    StatusPill('★ ${p.rating.toStringAsFixed(1)} / 5', color: c.warning),
                  ]),
                ]),
              ),
            ]),
          ),
          const SizedBox(height: 12),
          if (isAgent)
            _AgentStats(profile: p, openDeals: openDeals)
          else
            _FarmerStats(profile: p, openDeals: openDeals),
          const SizedBox(height: 12),
          MenuCard(children: [
            MenuTile(icon: Icons.history, title: context.tr('deal_history'), onTap: () => push(const DealHistoryScreen())),
            if (isAgent)
              MenuTile(
                icon: Icons.badge_outlined,
                title: context.tr('kyc_documents'),
                trailing: StatusPill(context.tr('vstatus_${kyc?.status ?? 'not_submitted'}'),
                    color: switch (kyc?.status) { 'approved' => c.success, 'rejected' => c.danger, 'pending' => c.warning, _ => c.textSecondary }),
                onTap: () => push(const KycDocumentsScreen()),
              ),
            if (!isAgent)
              MenuTile(icon: Icons.show_chart, title: context.tr('price_insights'), onTap: () => push(const PriceInsightsScreen())),
            MenuTile(
                icon: Icons.notifications_outlined,
                title: context.tr('notification_settings'),
                onTap: () => push(const NotificationSettingsScreen())),
            MenuTile(icon: Icons.tune, title: context.tr('settings'), onTap: () => push(const SettingsScreen())),
            MenuTile(icon: Icons.support_agent, title: context.tr('help_support'), onTap: () => push(const HelpScreen())),
            MenuTile(
              icon: Icons.logout,
              title: context.tr('sign_out'),
              color: c.danger,
              onTap: () => showSignOutSheet(context, ref),
            ),
          ]),
          const SizedBox(height: 16),
          Center(
            child: Text(
              '${context.tr('app_footer')} · v${ref.watch(appVersionProvider).valueOrNull ?? ''}',
              style: TextStyle(color: c.textMuted, fontSize: 12),
            ),
          ),
          Center(
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.phonelink_lock, size: 14, color: c.success),
              const SizedBox(width: 4),
              Text(context.tr('device_bound'), style: TextStyle(color: c.success, fontSize: 12)),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _AgentStats extends ConsumerWidget {
  const _AgentStats({required this.profile, required this.openDeals});
  final Profile profile;
  final int openDeals;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final bids = ref.watch(myBidsProvider).valueOrNull ?? const <MyBid>[];
    final active = bids.where((b) => b.status == 'active').length;
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 1.5,
      children: [
        StatTile(value: '${profile.completedDeals}', label: context.tr('deals_completed'), icon: Icons.handshake_outlined,
            color: c.primary),
        StatTile(value: '${profile.failedDeals}', label: context.tr('ghost_incidents'), icon: Icons.report_outlined,
            color: profile.failedDeals == 0 ? c.success : c.danger),
        StatTile(value: '$active', label: context.tr('active_bids'), icon: Icons.gavel),
        StatTile(value: '$openDeals', label: context.tr('won_pending'), icon: Icons.hourglass_top, color: c.warning),
      ],
    );
  }
}

class _FarmerStats extends ConsumerWidget {
  const _FarmerStats({required this.profile, required this.openDeals});
  final Profile profile;
  final int openDeals;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final listings = ref.watch(myListingsProvider).valueOrNull ?? const <Listing>[];
    final graded = listings.where((l) => l.qualityScore != null).toList();
    final avgQ = graded.isEmpty ? null : graded.fold<double>(0, (s, l) => s + l.qualityScore!) / graded.length;
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 1.5,
      children: [
        StatTile(value: '${listings.where((l) => l.status == ListingStatus.active).length}',
            label: context.tr('active_lots'), icon: Icons.storefront, color: c.success),
        StatTile(value: '${listings.where((l) => l.status == ListingStatus.completed).length}',
            label: context.tr('deals_completed'), icon: Icons.handshake_outlined, color: c.primary),
        StatTile(value: avgQ == null ? '-' : avgQ.toStringAsFixed(1), label: context.tr('avg_quality'),
            icon: Icons.verified_outlined),
        StatTile(value: '$openDeals', label: context.tr('deals_in_progress'), icon: Icons.hourglass_top, color: c.warning),
      ],
    );
  }
}

/// Screen 28: sign out, with a warning when bids or deals are still open.
Future<void> showSignOutSheet(BuildContext context, WidgetRef ref) async {
  final p = ref.read(profileProvider).valueOrNull;
  final bids = ref.read(myBidsProvider).valueOrNull?.where((b) => b.status == 'active').length ?? 0;
  final deals = ref.read(myDealsProvider).valueOrNull?.where((d) => d.isOpen).length ?? 0;
  final ok = await showModalBottomSheet<bool>(
    context: context,
    builder: (ctx) {
      final c = ctx.c;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              IconCircle(icon: Icons.logout, color: c.danger, size: 52),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(ctx.tr('sign_out_title'), style: Theme.of(ctx).textTheme.titleLarge),
                  Text(ctx.tr('signed_in_as', {'name': p?.fullName ?? ''}), style: TextStyle(color: c.textSecondary)),
                ]),
              ),
            ]),
            if (bids > 0 || deals > 0) ...[
              const SizedBox(height: 16),
              InfoBanner(
                title: ctx.tr('open_work_title'),
                text: ctx.tr('open_work_body', {'bids': bids, 'deals': deals}),
                icon: Icons.warning_amber,
                color: c.warning,
              ),
            ],
            const SizedBox(height: 20),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: c.danger),
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(Icons.logout),
              label: Text(ctx.tr('sign_out')),
            ),
            const SizedBox(height: 8),
            OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('stay_signed_in'))),
          ]),
        ),
      );
    },
  );
  if (ok != true) return;
  await Push.unregister(ref.read(supabaseProvider));
  await ref.read(repoProvider).signOut();
}
