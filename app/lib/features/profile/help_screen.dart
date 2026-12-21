import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/widgets.dart';

/// Screen 43: support contacts (app_settings support_phone / support_email) and answers to common questions.
class HelpScreen extends ConsumerStatefulWidget {
  const HelpScreen({super.key});
  @override
  ConsumerState<HelpScreen> createState() => _HelpScreenState();
}

class _HelpScreenState extends ConsumerState<HelpScreen> {
  String _q = '';

  static const _faq = ['grading', 'price', 'demo', 'anonymous', 'window', 'ghosting', 'kyc', 'photos', 'location', 'data'];

  Future<void> _open(Uri u) async {
    if (!await launchUrl(u, mode: LaunchMode.externalApplication) && mounted) showInfo(context, u.toString());
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final cfg = ref.watch(appConfigProvider).valueOrNull ?? const {};
    final phone = pkPhoneDigits('${cfg['support_phone'] ?? ''}');
    final email = '${cfg['support_email'] ?? ''}';
    final items = _faq
        .where((k) => _q.isEmpty ||
            context.tr('faq_${k}_q').toLowerCase().contains(_q) ||
            context.tr('faq_${k}_a').toLowerCase().contains(_q))
        .toList();

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('help_support'))),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        SectionTitle(context.tr('contact_us')),
        if (phone == null && email.isEmpty)
          InfoBanner(text: context.tr('support_not_set'), icon: Icons.info_outline, color: c.textSecondary)
        else
          MenuCard(children: [
            if (phone != null)
              MenuTile(
                icon: Icons.chat_outlined,
                color: c.success,
                title: context.tr('whatsapp_support'),
                subtitle: phoneDisplay(phone),
                onTap: () => _open(Uri.parse('https://wa.me/$phone')),
              ),
            if (phone != null)
              MenuTile(
                icon: Icons.call_outlined,
                title: context.tr('call_helpline'),
                subtitle: phoneDisplay(phone),
                onTap: () => _open(Uri(scheme: 'tel', path: '+$phone')),
              ),
            if (email.isNotEmpty)
              MenuTile(
                icon: Icons.mail_outline,
                title: context.tr('email_support'),
                subtitle: email,
                onTap: () => _open(Uri(scheme: 'mailto', path: email, query: 'subject=DigiArht')),
              ),
          ]),
        SectionTitle(context.tr('knowledge_base')),
        TextField(
          decoration: InputDecoration(hintText: context.tr('search_help'), prefixIcon: const Icon(Icons.search)),
          onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
        ),
        const SizedBox(height: 12),
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(context.tr('no_results'), textAlign: TextAlign.center, style: TextStyle(color: c.textSecondary)),
          )
        else
          AppCard(
            padding: EdgeInsets.zero,
            child: Column(children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) Divider(height: 1, color: c.border),
                Theme(
                  data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    tilePadding: const EdgeInsets.symmetric(horizontal: 16),
                    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    iconColor: c.primary,
                    collapsedIconColor: c.textSecondary,
                    title: Text(context.tr('faq_${items[i]}_q'), style: const TextStyle(fontWeight: FontWeight.w600)),
                    children: [
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(context.tr('faq_${items[i]}_a'), style: TextStyle(color: c.textSecondary, height: 1.45)),
                      ),
                    ],
                  ),
                ),
              ],
            ]),
          ),
      ]),
    );
  }
}
