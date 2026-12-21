import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/push.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/widgets.dart';

/// The group a notification kind belongs to (also in supabase/functions/push/index.ts).
String notificationGroup(String kind) => switch (kind) {
      'new_bid' => 'new_bid',
      'outbid' => 'outbid',
      'listing_closed' || 'listing_reopened' => 'listings',
      'verification_approved' || 'verification_rejected' => 'account',
      _ => 'deals',
    };

/// Screen 27: which events also come as a push. Every event always reaches the in-app inbox (FR-28), and deal
/// events cannot be turned off: a deal has a deadline.
class NotificationSettingsScreen extends ConsumerStatefulWidget {
  const NotificationSettingsScreen({super.key});
  @override
  ConsumerState<NotificationSettingsScreen> createState() => _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState extends ConsumerState<NotificationSettingsScreen> {
  Map<String, dynamic>? _prefs;
  bool _saving = false;

  Future<void> _set(String group, bool on) async {
    final next = {...?_prefs, group: on};
    setState(() {
      _prefs = next;
      _saving = true;
    });
    try {
      await ref.read(repoProvider).updateProfile(notificationPrefs: next);
      ref.invalidate(profileProvider);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final p = ref.watch(profileProvider).valueOrNull;
    _prefs ??= p == null ? null : Map<String, dynamic>.from(p.notificationPrefs);
    final prefs = _prefs ?? const {};
    final isAgent = p?.role == UserRole.agent;
    bool on(String g) => prefs[g] != false;

    Widget tile(String group, IconData icon, {bool locked = false}) => SwitchListTile(
          secondary: Icon(icon, color: c.primary),
          title: Text(context.tr('ns_${group}_title'), style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(context.tr('ns_${group}_sub'), style: TextStyle(color: c.textSecondary, fontSize: 13)),
          value: locked ? true : on(group),
          onChanged: locked || _saving ? null : (v) => _set(group, v),
        );

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('notification_settings'))),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        AppCard(
          child: Row(children: [
            IconCircle(icon: Push.ready ? Icons.notifications_active : Icons.notifications_paused_outlined,
                color: Push.ready ? c.success : c.warning),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(context.tr(Push.ready ? 'push_on' : 'push_off'), style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(context.tr(Push.ready ? 'push_on_sub' : 'push_off_sub'),
                    style: TextStyle(color: c.textSecondary, fontSize: 13)),
              ]),
            ),
          ]),
        ),
        SectionTitle(context.tr(isAgent ? 'ns_auction_alerts' : 'ns_listing_alerts')),
        MenuCard(children: [
          if (!isAgent) tile('new_bid', Icons.gavel),
          if (isAgent) tile('outbid', Icons.trending_up),
          tile('listings', Icons.storefront_outlined),
          if (isAgent) tile('account', Icons.verified_user_outlined),
        ]),
        SectionTitle(context.tr('ns_deal_safeguards'),
            trailing: StatusPill(context.tr('always_on'), color: c.textSecondary, icon: Icons.lock_outline)),
        MenuCard(children: [tile('deals', Icons.handshake_outlined, locked: true)]),
        const SizedBox(height: 16),
        InfoBanner(text: context.tr('ns_inbox_note'), icon: Icons.inbox_outlined),
      ]),
    );
  }
}
