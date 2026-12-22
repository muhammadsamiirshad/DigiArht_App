import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/widgets.dart';
import '../kyc/kyc_screens.dart';
import '../profile/profile_tab.dart';
import 'my_bids_tab.dart';
import 'penalty_screen.dart';
import 'radar_tab.dart';
import 'listings_tab.dart';

/// Commission agent workspace (FR-02): Radar, Listings, My bids, Profile (screens 12, 14, 20, 24).
class AgentShell extends ConsumerStatefulWidget {
  const AgentShell({super.key});
  @override
  ConsumerState<AgentShell> createState() => _AgentShellState();
}

class _AgentShellState extends ConsumerState<AgentShell> {
  int _tab = 0;
  final _opened = <int>{0}; // a tab is built the first time it is opened, then kept (faster start)

  static const _tabs = [RadarTab(), ListingsTab(), MyBidsTab(), ProfileTab()];

  @override
  Widget build(BuildContext context) => Scaffold(
        body: IndexedStack(index: _tab, children: [
          for (var i = 0; i < _tabs.length; i++) _opened.contains(i) ? _tabs[i] : const SizedBox.shrink(),
        ]),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (i) {
            setState(() {
              _tab = i;
              _opened.add(i);
            });
            if (i == 2) ref.invalidate(myBidsProvider);
          },
          destinations: [
            NavigationDestination(icon: const Icon(Icons.radar), label: context.tr('nav_radar')),
            NavigationDestination(icon: const Icon(Icons.view_list_outlined), selectedIcon: const Icon(Icons.view_list),
                label: context.tr('nav_listings')),
            NavigationDestination(icon: const Icon(Icons.gavel_outlined), selectedIcon: const Icon(Icons.gavel),
                label: context.tr('nav_my_bids')),
            NavigationDestination(icon: const Icon(Icons.person_outline), selectedIcon: const Icon(Icons.person),
                label: context.tr('nav_profile')),
          ],
        ),
      );
}

/// Strip above the radar and the list while the agent cannot bid: identity not approved (FR-17) or a
/// bidding ban after a reported deal (FR-26).
class BiddingStatusStrip extends ConsumerWidget {
  const BiddingStatusStrip({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final st = ref.watch(agentStatusProvider).valueOrNull;
    if (st == null || st.canBid) return const SizedBox.shrink();
    if (st.isPenalised) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: InfoBanner(
          title: context.tr('bidding_banned'),
          text: context.tr('bidding_banned_until', {'date': dateTimeText(st.penalisedUntil!)}),
          icon: Icons.block,
          color: c.danger,
          action: context.tr('details'),
          onAction: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PenaltyScreen())),
        ),
      );
    }
    final kyc = ref.watch(kycProvider).valueOrNull;
    final pending = kyc?.status == 'pending';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: InfoBanner(
        title: context.tr(pending ? 'kyc_pending_title' : 'verify_to_bid'),
        text: context.tr(pending ? 'kyc_pending_short' : 'verify_to_bid_body'),
        icon: pending ? Icons.hourglass_top : Icons.badge_outlined,
        color: pending ? c.warning : c.primary,
        action: context.tr(pending ? 'details' : 'start_verification'),
        onAction: () async {
          await Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => pending || kyc?.status == 'rejected' ? const KycDocumentsScreen() : KycFlowScreen(previous: kyc)));
          ref.invalidate(kycProvider);
          ref.invalidate(agentStatusProvider);
        },
      ),
    );
  }
}
