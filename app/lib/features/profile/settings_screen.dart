import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/env.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../core/validators.dart';
import '../../grading/grading_api.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';
import '../common/district_picker.dart';
import '../common/widgets.dart';
import 'profile_tab.dart' show showSignOutSheet;

final _modelHealthProvider = FutureProvider.autoDispose<ApiHealth?>((ref) => ref.watch(repoProvider).modelHealth());

/// Screen 42: appearance, language (FR-03), my details, the grading model's status, about.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final mode = ref.watch(themeModeProvider);
    final size = ref.watch(displaySizeProvider);
    final p = ref.watch(profileProvider).valueOrNull;
    final version = ref.watch(appVersionProvider).valueOrNull ?? '';

    Widget themeOption(ThemeMode m, IconData icon, String label) {
      final on = mode == m;
      return Expanded(
        child: AppCard(
          padding: const EdgeInsets.symmetric(vertical: 14),
          borderColor: on ? c.primary : null,
          color: on ? c.primaryMuted.withValues(alpha: .35) : null,
          onTap: () => ref.read(themeModeProvider.notifier).set(m),
          child: Column(children: [
            Icon(icon, color: on ? c.primary : c.textSecondary),
            const SizedBox(height: 6),
            Text(label, style: TextStyle(fontWeight: FontWeight.w600, color: on ? c.primary : c.text, fontSize: 13)),
          ]),
        ),
      );
    }

    Widget sizeOption(DisplaySize s, IconData icon, String label) {
      final on = size == s;
      return Expanded(
        child: AppCard(
          padding: const EdgeInsets.symmetric(vertical: 12),
          borderColor: on ? c.primary : null,
          color: on ? c.primaryMuted.withValues(alpha: .35) : null,
          onTap: () => ref.read(displaySizeProvider.notifier).set(s),
          child: Column(children: [
            Icon(icon, color: on ? c.primary : c.textSecondary),
            const SizedBox(height: 6),
            Text(label, style: TextStyle(fontWeight: FontWeight.w600, color: on ? c.primary : c.text, fontSize: 13)),
          ]),
        ),
      );
    }

    Widget langOption(String code, String label, String sub) {
      final on = Localizations.localeOf(context).languageCode == code;
      return ListTile(
        trailing: Icon(on ? Icons.radio_button_checked : Icons.radio_button_off, color: on ? c.primary : c.textMuted),
        onTap: () async {
          await ref.read(localeProvider.notifier).set(code);
          try {
            await ref.read(repoProvider).updateProfile(language: code);
          } catch (_) {}
        },
        title: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(sub, style: TextStyle(color: c.textSecondary, fontSize: 13)),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('settings'))),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        SectionTitle(context.tr('appearance')),
        Row(children: [
          themeOption(ThemeMode.system, Icons.brightness_auto, context.tr('theme_system')),
          const SizedBox(width: 10),
          themeOption(ThemeMode.dark, Icons.dark_mode_outlined, context.tr('theme_dark')),
          const SizedBox(width: 10),
          themeOption(ThemeMode.light, Icons.light_mode_outlined, context.tr('theme_light')),
        ]),
        SectionTitle(context.tr('display_size')),
        Row(children: [
          sizeOption(DisplaySize.compact, Icons.zoom_out, context.tr('display_compact')),
          const SizedBox(width: 10),
          sizeOption(DisplaySize.standard, Icons.zoom_in, context.tr('display_standard')),
        ]),
        SectionTitle(context.tr('language')),
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(children: [
            langOption('ur', 'اردو', context.tr('lang_ur_sub')),
            Divider(height: 1, color: c.border),
            langOption('en', 'English', context.tr('lang_en_sub')),
          ]),
        ),
        if (p != null) ...[
          SectionTitle(context.tr('my_details')),
          MenuCard(children: [
            MenuTile(
              icon: Icons.person_outline,
              title: context.tr('full_name'),
              subtitle: p.fullName,
              onTap: () => _edit(context, ref, 'name', p.fullName),
            ),
            MenuTile(
              icon: Icons.location_city,
              title: context.tr('district'),
              subtitle: districtLabel(context, p.district),
              onTap: () => _editDistrict(context, ref, p.district),
            ),
            if ((p.phone ?? '').isNotEmpty)
              MenuTile(icon: Icons.phone_android, title: context.tr('sign_in_phone'), subtitle: phoneDisplay(p.phone))
            else
              MenuTile(
                icon: Icons.phone_outlined,
                title: context.tr('contact_number'),
                subtitle: phoneDisplay(p.contactPhone),
                onTap: () => _edit(context, ref, 'contact', p.contactPhone ?? ''),
              ),
            if ((p.email ?? '').isNotEmpty) MenuTile(icon: Icons.alternate_email, title: context.tr('email'), subtitle: p.email),
          ]),
        ],
        SectionTitle(context.tr('grading_model')),
        AppCard(
          child: !Env.modelConnected
              ? _modelRow(context, Icons.error_outline, c.danger, context.tr('model_not_set'))
              : ref.watch(_modelHealthProvider).when(
                    loading: () => Row(children: [
                      const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                      const SizedBox(width: 12),
                      Text(context.tr('model_checking')),
                    ]),
                    error: (_, __) => _modelRow(context, Icons.error_outline, c.danger, context.tr('model_unreachable')),
                    data: (h) => h == null
                        ? _modelRow(context, Icons.error_outline, c.danger, context.tr('model_unreachable'))
                        : h.ready
                            ? _modelRow(context, Icons.check_circle, c.success, context.tr('model_ready'))
                            : _modelRow(context, Icons.hourglass_top, c.warning, context.tr('model_starting')),
                  ),
        ),
        SectionTitle(context.tr('about')),
        AppCard(
          child: Column(children: [
            KeyValue(context.tr('app_version'), version),
            const SizedBox(height: 6),
            Text(context.tr('about_body'), style: TextStyle(color: c.textSecondary, fontSize: 13, height: 1.4)),
          ]),
        ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(foregroundColor: c.danger),
          onPressed: () async {
            await showSignOutSheet(context, ref);
            if (context.mounted && ref.read(supabaseProvider).auth.currentSession == null) {
              Navigator.of(context).popUntil((r) => r.isFirst);
            }
          },
          icon: const Icon(Icons.logout),
          label: Text(context.tr('sign_out')),
        ),
      ]),
    );
  }

  Widget _modelRow(BuildContext context, IconData icon, Color color, String text) => Row(children: [
        Icon(icon, color: color),
        const SizedBox(width: 12),
        Expanded(child: Text(text)),
      ]);

  Future<void> _editDistrict(BuildContext context, WidgetRef ref, String? current) async {
    final d = await pickDistrict(context, current: current);
    if (d == null || d.name == current || !context.mounted) return;
    try {
      await ref.read(repoProvider).updateProfile(district: d.name);
      ref.invalidate(profileProvider);
      if (context.mounted) showSuccess(context, context.tr('saved'));
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  /// Edit the name or the contact number in a small dialog.
  Future<void> _edit(BuildContext context, WidgetRef ref, String field, String current) async {
    final ctl = TextEditingController(text: current);
    final isPhone = field == 'contact';
    final v = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(context.tr(isPhone ? 'contact_number' : 'full_name')),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: isPhone ? TextInputType.phone : TextInputType.name,
          textCapitalization: isPhone ? TextCapitalization.none : TextCapitalization.words,
          inputFormatters: isPhone
              ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')), LengthLimitingTextInputFormatter(16)]
              : Validators.nameInput,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(context.tr('cancel'))),
          FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(88, 44)),
              onPressed: () => Navigator.pop(c, ctl.text.trim()),
              child: Text(context.tr('save'))),
        ],
      ),
    );
    if (v == null || !context.mounted) return;
    try {
      final repo = ref.read(repoProvider);
      if (isPhone) {
        final phone = normalisePkPhone(v);
        if (phone == null) return showInfo(context, context.tr('phone_invalid'));
        await repo.updateProfile(contactPhone: phone);
      } else {
        final name = Validators.personName(v);
        if (name == null) return showInfo(context, context.tr('name_invalid'));
        await repo.updateProfile(name: name);
      }
      ref.invalidate(profileProvider);
      if (context.mounted) showSuccess(context, context.tr('saved'));
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }
}
