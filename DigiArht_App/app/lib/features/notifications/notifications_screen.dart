import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../agent/agent_listing_screen.dart';
import '../agent/penalty_screen.dart';
import '../agent/place_bid_screen.dart';
import '../common/widgets.dart';
import '../deals/deal_screen.dart';
import '../farmer/farmer_listing_screen.dart';
import '../kyc/kyc_screens.dart';

/// the shared live inbox (state/providers.dart)
final notificationsProvider = notificationsStreamProvider;

IconData notificationIcon(String kind) => switch (kind) {
      'new_bid' => Icons.gavel,
      'outbid' => Icons.trending_up,
      'bid_accepted' || 'deal_started' || 'deal_completed' || 'deal_confirmed_by_other' => Icons.handshake_outlined,
      'verification_approved' => Icons.verified,
      'verification_rejected' || 'penalty' => Icons.error_outline,
      'listing_reopened' => Icons.storefront,
      'listing_closed' || 'deal_expired' => Icons.timer_off_outlined,
      _ => Icons.notifications,
    };

Color notificationColor(BuildContext context, String kind) => switch (kind) {
      'new_bid' || 'bid_accepted' || 'deal_completed' || 'verification_approved' => context.c.success,
      'outbid' || 'deal_expired' => context.c.warning,
      'verification_rejected' || 'penalty' => context.c.danger,
      _ => context.c.primary,
    };

/// Screen 41: the same events as the push notifications (FR-28), live, by type and day.
class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  static const _bidKinds = {'new_bid', 'outbid', 'listing_closed', 'listing_reopened'};

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(notificationsProvider);
    final tabs = <(String, bool Function(AppNotification))>[
      ('all', (_) => true),
      ('tab_bids', (n) => _bidKinds.contains(n.kind)),
      ('tab_deals', (n) => !_bidKinds.contains(n.kind)),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.tr('notifications')),
          actions: [
            TextButton(onPressed: () => ref.read(repoProvider).markAllRead(), child: Text(context.tr('mark_all_read'))),
          ],
          bottom: TabBar(tabs: [
            for (final t in tabs)
              Tab(
                text: list.valueOrNull == null
                    ? context.tr(t.$1)
                    : '${context.tr(t.$1)} (${list.value!.where(t.$2).where((n) => n.readAt == null).length})',
              ),
          ]),
        ),
        body: AsyncBody<List<AppNotification>>(
          value: list,
          onRetry: () => ref.invalidate(notificationsProvider),
          data: (items) => TabBarView(children: [
            for (final t in tabs) _List(items: items.where(t.$2).toList()),
          ]),
        ),
      ),
    );
  }
}

class _List extends ConsumerWidget {
  const _List({required this.items});
  final List<AppNotification> items;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    if (items.isEmpty) {
      return EmptyView(icon: Icons.notifications_none, title: context.tr('all_caught_up'), text: context.tr('no_notifications'));
    }
    final now = DateTime.now();
    bool today(DateTime d) {
      final l = d.toLocal();
      return l.year == now.year && l.month == now.month && l.day == now.day;
    }

    final groups = <(String, List<AppNotification>)>[
      ('today', items.where((n) => today(n.createdAt)).toList()),
      ('earlier', items.where((n) => !today(n.createdAt)).toList()),
    ].where((g) => g.$2.isNotEmpty).toList();

    return ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
      for (final g in groups) ...[
        SectionTitle(context.tr(g.$1)),
        for (final n in g.$2)
          AppCard(
            margin: const EdgeInsets.only(bottom: 10),
            borderColor: n.readAt == null ? notificationColor(context, n.kind).withValues(alpha: .5) : null,
            onTap: () {
              if (n.readAt == null) ref.read(repoProvider).markRead(n.id);
              openNotificationTarget(Navigator.of(context), ref.read(profileProvider).valueOrNull?.role, n.kind, n.data);
            },
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              IconCircle(icon: notificationIcon(n.kind), color: notificationColor(context, n.kind), size: 42),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(
                      child: Text(context.tr('n_${n.kind}_title'),
                          style: TextStyle(fontWeight: n.readAt == null ? FontWeight.w700 : FontWeight.w500)),
                    ),
                    Text(agoText(n.createdAt, now: context.tr('just_now')), style: TextStyle(color: c.textMuted, fontSize: 12)),
                  ]),
                  const SizedBox(height: 2),
                  Text(
                    context.tr('n_${n.kind}_body', {
                      'amount': n.data['amount'] is num ? rs(n.data['amount'] as num) : '',
                      'reason': n.data['reason'] ?? n.data['note'] ?? '',
                      'date': n.data['until'] is String ? dateText(DateTime.parse(n.data['until'] as String).toLocal()) : '',
                    }),
                    style: TextStyle(color: c.textSecondary, fontSize: 14),
                  ),
                ]),
              ),
              if (n.readAt == null)
                Padding(
                  padding: const EdgeInsets.only(left: 8, top: 4),
                  child: Container(width: 8, height: 8, decoration: BoxDecoration(color: c.primary, shape: BoxShape.circle)),
                ),
            ]),
          ),
      ],
    ]);
  }
}

/// Where a notification leads, from the inbox or from a tapped push (FR-28).
void openNotificationTarget(NavigatorState nav, UserRole? role, String kind, Map<String, dynamic> data) {
  final dealId = data['deal_id'] as String?;
  final listingId = data['listing_id'] as String?;
  Widget? page;
  if (kind.startsWith('verification_')) {
    page = const KycDocumentsScreen();
  } else if (kind == 'penalty') {
    page = const PenaltyScreen();
  } else if (dealId != null && kind != 'deal_expired') {
    page = DealScreen(dealId: dealId);
  } else if (listingId != null && role == UserRole.farmer) {
    page = FarmerListingScreen(listingId: listingId);
  } else if (listingId != null && role == UserRole.agent && kind == 'outbid') {
    page = PlaceBidScreen(listingId: listingId, outbid: true);
  } else if (listingId != null && role == UserRole.agent) {
    page = AgentListingScreen(listingId: listingId);
  }
  if (page != null) nav.push(MaterialPageRoute(builder: (_) => page!));
}
