import 'dart:async';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthException, PostgrestException, StorageException;

import '../../core/api_client.dart';
import '../../core/format.dart';
import '../../core/location.dart';
import '../../core/theme.dart';
import '../../l10n/l10n.dart';
import '../../state/providers.dart';

// =====================================================================================================
// Messages
// =====================================================================================================

/// Any error -> a message in the user's language.
String errorText(BuildContext context, Object error) {
  if (error is ApiException) {
    final key = 'err_${error.code}';
    final t = context.tr(key, error.detail.map((k, v) => MapEntry(k, v)));
    return t == key ? context.tr('err_generic') : t;
  }
  if (error is LocationException) return context.tr('err_${error.code}');
  if (error is PostgrestException) {
    final code = error.message.split('\n').first.trim();
    final t = context.tr('err_$code');
    if (t != 'err_$code') return t;
    if (error.message.contains('duplicate key') && error.message.contains('device_id')) {
      return context.tr('err_DEVICE_ALREADY_USED');
    }
  }
  if (error is AuthException) {
    final m = error.message.toLowerCase();
    if (m.contains('invalid login')) return context.tr('err_AUTH_BAD_LOGIN');
    if (m.contains('already registered') || m.contains('already been registered')) {
      return context.tr('err_AUTH_EMAIL_TAKEN');
    }
    if (m.contains('not confirmed')) return context.tr('err_AUTH_EMAIL_NOT_CONFIRMED');
    if (m.contains('rate limit') || m.contains('security purposes')) return context.tr('err_AUTH_RATE_LIMIT');
    if (m.contains('not authorized')) return context.tr('err_AUTH_EMAIL_NOT_AUTHORIZED');
    if (m.contains('password')) return context.tr('err_AUTH_WEAK_PASSWORD');
    if (m.contains('token') || m.contains('otp') || m.contains('expired')) return context.tr('otp_wrong');
    if (m.contains('phone') && m.contains('provider')) return context.tr('err_AUTH_PHONE_DISABLED');
  }
  if (error is StorageException) return context.tr('err_UPLOAD_FAILED');
  final s = error.toString();
  if (s.contains('SocketException') || s.contains('Failed host lookup') || s.contains('ClientException')) {
    return context.tr('err_NETWORK_OFFLINE');
  }
  if (s.contains('duplicate key') && s.contains('device_id')) return context.tr('err_DEVICE_ALREADY_USED');
  return context.tr('err_generic');
}

void showError(BuildContext context, Object error) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Row(children: [
        const Icon(Icons.error_outline, color: Colors.white, size: 20),
        const SizedBox(width: 10),
        Expanded(child: Text(errorText(context, error), style: const TextStyle(color: Colors.white))),
      ]),
      backgroundColor: context.c.danger,
    ));
}

void showInfo(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

void showSuccess(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Row(children: [
        const Icon(Icons.check_circle, color: Colors.white, size: 20),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: const TextStyle(color: Colors.white))),
      ]),
      backgroundColor: context.c.success,
    ));
}

/// Confirmation as a bottom sheet (design: sign out, accept bid, place bid).
Future<bool> confirm(BuildContext context,
    {required String title, required String body, String? ok, bool danger = false, IconData? icon}) async {
  final r = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            if (icon != null) ...[
              IconCircle(icon: icon, color: danger ? c.c.danger : c.c.primary, size: 48),
              const SizedBox(width: 14),
            ],
            Expanded(child: Text(title, style: Theme.of(c).textTheme.titleLarge)),
          ]),
          const SizedBox(height: 12),
          Text(body, style: TextStyle(color: c.c.textSecondary, height: 1.4)),
          const SizedBox(height: 24),
          FilledButton(
            style: danger ? FilledButton.styleFrom(backgroundColor: c.c.danger) : null,
            onPressed: () => Navigator.pop(c, true),
            child: Text(ok ?? context.tr('confirm')),
          ),
          const SizedBox(height: 10),
          OutlinedButton(onPressed: () => Navigator.pop(c, false), child: Text(context.tr('cancel'))),
        ]),
      ),
    ),
  );
  return r == true;
}

// =====================================================================================================
// States: loading (skeletons, screen 47), empty (45), error (46)
// =====================================================================================================

class Loading extends StatelessWidget {
  const Loading({super.key, this.text});
  final String? text;
  @override
  Widget build(BuildContext context) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const CircularProgressIndicator(),
          if (text != null) ...[const SizedBox(height: 16), Text(text!, textAlign: TextAlign.center)],
        ]),
      );
}

/// A grey block that pulses while data loads.
class SkeletonBox extends StatefulWidget {
  const SkeletonBox({super.key, this.height = 16, this.width, this.radius = 8});
  final double height;
  final double? width;
  final double radius;
  @override
  State<SkeletonBox> createState() => _SkeletonBoxState();
}

class _SkeletonBoxState extends State<SkeletonBox> with SingleTickerProviderStateMixin {
  late final AnimationController _a =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);
  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: Tween(begin: 0.45, end: 1.0).animate(_a),
        child: Container(
          height: widget.height,
          width: widget.width,
          decoration: BoxDecoration(color: context.c.elevated, borderRadius: BorderRadius.circular(widget.radius)),
        ),
      );
}

/// Placeholder cards for a list that is loading.
class SkeletonList extends StatelessWidget {
  const SkeletonList({super.key, this.count = 4, this.padding = const EdgeInsets.all(16)});
  final int count;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => ListView(
        padding: padding,
        physics: const NeverScrollableScrollPhysics(),
        children: [
          for (var i = 0; i < count; i++)
            AppCard(
              margin: const EdgeInsets.only(bottom: 12),
              child: Row(children: [
                const SkeletonBox(height: 48, width: 48, radius: 24),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: const [
                    SkeletonBox(height: 16, width: 160),
                    SizedBox(height: 10),
                    SkeletonBox(height: 12),
                    SizedBox(height: 6),
                    SkeletonBox(height: 12, width: 100),
                  ]),
                ),
              ]),
            ),
        ],
      );
}

class ErrorView extends StatelessWidget {
  const ErrorView({super.key, required this.error, this.onRetry});
  final Object error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            IconCircle(icon: Icons.cloud_off_outlined, color: context.c.danger, size: 72),
            const SizedBox(height: 16),
            Text(context.tr('something_wrong'), style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(errorText(context, error), textAlign: TextAlign.center, style: TextStyle(color: context.c.textSecondary)),
            const SizedBox(height: 6),
            Text(context.tr('data_safe'), textAlign: TextAlign.center,
                style: TextStyle(color: context.c.success, fontSize: 13)),
            if (onRetry != null) ...[
              const SizedBox(height: 20),
              FilledButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh), label: Text(context.tr('retry'))),
            ],
          ]),
        ),
      );
}

class EmptyView extends StatelessWidget {
  const EmptyView({super.key, required this.icon, required this.text, this.title, this.action, this.onAction});
  final IconData icon;
  final String text;
  final String? title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            IconCircle(icon: icon, color: context.c.primary, size: 80),
            const SizedBox(height: 18),
            if (title != null) ...[
              Text(title!, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
            ],
            Text(text, textAlign: TextAlign.center, style: TextStyle(color: context.c.textSecondary, height: 1.4)),
            if (action != null && onAction != null) ...[
              const SizedBox(height: 20),
              FilledButton(onPressed: onAction, child: Text(action!)),
            ],
          ]),
        ),
      );
}

/// Shows loading / error / data of an AsyncValue with the shared states.
class AsyncBody<T> extends StatelessWidget {
  const AsyncBody({super.key, required this.value, required this.data, this.onRetry, this.skeleton = true});
  final AsyncValue<T> value;
  final Widget Function(T) data;
  final VoidCallback? onRetry;
  final bool skeleton;
  @override
  Widget build(BuildContext context) => value.when(
        skipLoadingOnRefresh: true,
        skipLoadingOnReload: true,
        loading: () => skeleton ? const SkeletonList() : const Loading(),
        error: (e, _) => ErrorView(error: e, onRetry: onRetry),
        data: data,
      );
}

// =====================================================================================================
// Building blocks of the design
// =====================================================================================================

class AppCard extends StatelessWidget {
  const AppCard({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.margin,
      this.onTap, this.color, this.borderColor});
  final Widget child;
  final EdgeInsets padding;
  final EdgeInsets? margin;
  final VoidCallback? onTap;
  final Color? color;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) => Padding(
        padding: margin ?? EdgeInsets.zero,
        child: Material(
          color: color ?? context.c.surface,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.card),
              side: BorderSide(color: borderColor ?? context.c.border)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(onTap: onTap, child: Padding(padding: padding, child: child)),
        ),
      );
}

class IconCircle extends StatelessWidget {
  const IconCircle({super.key, required this.icon, required this.color, this.size = 44});
  final IconData icon;
  final Color color;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: color.withValues(alpha: 0.15), shape: BoxShape.circle),
        child: Icon(icon, color: color, size: size * 0.5),
      );
}

/// A small coloured label: "Highest", "Outbid", "Verified", "Pending".
class StatusPill extends StatelessWidget {
  const StatusPill(this.text, {super.key, required this.color, this.icon});
  final String text;
  final Color color;
  final IconData? icon;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: color.withValues(alpha: 0.4))),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 14, color: color), const SizedBox(width: 4)],
          Text(text, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
        ]),
      );
}

/// The purple DEMO tag on everything graded by the demo grader.
class DemoTag extends StatelessWidget {
  const DemoTag({super.key, this.small = false});
  final bool small;
  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.symmetric(horizontal: small ? 4 : 6, vertical: small ? 1 : 2),
        decoration: BoxDecoration(color: context.c.demo, borderRadius: BorderRadius.circular(4)),
        child: Text('DEMO',
            style: TextStyle(color: Colors.white, fontSize: small ? 8 : 10, fontWeight: FontWeight.w700, letterSpacing: .5)),
      );
}

/// Number + label tile (home and profile stats).
class StatTile extends StatelessWidget {
  const StatTile({super.key, required this.value, required this.label, this.icon, this.color, this.onTap});
  final String value;
  final String label;
  final IconData? icon;
  final Color? color;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => AppCard(
        onTap: onTap,
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text(value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: color ?? context.c.text)),
            ),
            if (icon != null) Icon(icon, size: 20, color: color ?? context.c.textSecondary),
          ]),
          const SizedBox(height: 4),
          Text(label, maxLines: 2, style: TextStyle(color: context.c.textSecondary, fontSize: 13)),
        ]),
      );
}

/// Coloured strip with an icon: info, warning, danger, success.
class InfoBanner extends StatelessWidget {
  const InfoBanner({super.key, required this.text, this.icon = Icons.info_outline, this.color, this.title,
      this.action, this.onAction});
  final String text;
  final String? title;
  final IconData icon;
  final Color? color;
  final String? action;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) {
    final col = color ?? context.c.primary;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: col.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppRadius.button),
        border: Border.all(color: col.withValues(alpha: 0.35)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: col, size: 22),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (title != null) ...[
              Text(title!, style: TextStyle(color: col, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
            ],
            Text(text, style: TextStyle(color: context.c.text, fontSize: 14, height: 1.35)),
            if (action != null && onAction != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                    style: TextButton.styleFrom(padding: EdgeInsets.zero, foregroundColor: col),
                    onPressed: onAction,
                    child: Text(action!)),
              ),
          ]),
        ),
      ]),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 10),
        child: Row(children: [
          Expanded(
            child: Text(text.toUpperCase(),
                style: TextStyle(
                    color: context.c.textSecondary, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
          ),
          if (trailing != null) trailing!,
        ]),
      );
}

class KeyValue extends StatelessWidget {
  const KeyValue(this.k, this.v, {super.key, this.valueColor, this.bold = false});
  final String k;
  final String v;
  final Color? valueColor;
  final bool bold;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 5, child: Text(k, style: TextStyle(color: context.c.textSecondary))),
          const SizedBox(width: 8),
          Expanded(
            flex: 6,
            child: Text(v,
                textAlign: TextAlign.end,
                style: TextStyle(
                    fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                    fontSize: bold ? 17 : 15,
                    color: valueColor ?? context.c.text)),
          ),
        ]),
      );
}

/// A row in a menu card (profile, settings).
class MenuTile extends StatelessWidget {
  const MenuTile({super.key, required this.icon, required this.title, this.subtitle, this.onTap, this.trailing,
      this.color});
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;
  final Color? color;
  @override
  Widget build(BuildContext context) => ListTile(
        onTap: onTap,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(color: (color ?? context.c.primary).withValues(alpha: .12),
              borderRadius: BorderRadius.circular(10)),
          child: Icon(icon, color: color ?? context.c.primary, size: 22),
        ),
        title: Text(title, style: TextStyle(fontWeight: FontWeight.w600, color: color ?? context.c.text)),
        subtitle: subtitle == null ? null : Text(subtitle!, style: TextStyle(color: context.c.textSecondary, fontSize: 13)),
        trailing: trailing ?? (onTap == null ? null : Icon(Icons.chevron_right, color: context.c.textMuted)),
      );
}

/// Card holding menu rows with dividers.
class MenuCard extends StatelessWidget {
  const MenuCard({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => AppCard(
        padding: EdgeInsets.zero,
        child: Column(children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Divider(height: 1, indent: 72, color: context.c.border),
            children[i],
          ],
        ]),
      );
}

/// Initials in a circle.
class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.name, this.size = 56, this.verified = false});
  final String name;
  final double size;
  final bool verified;
  @override
  Widget build(BuildContext context) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    final initials = parts.isEmpty ? '?' : parts.take(2).map((p) => p.characters.first.toUpperCase()).join();
    return Stack(clipBehavior: Clip.none, children: [
      Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: context.c.primaryMuted,
          shape: BoxShape.circle,
          border: Border.all(color: context.c.primary, width: 2),
        ),
        child: Text(initials,
            style: TextStyle(fontSize: size * 0.36, fontWeight: FontWeight.w700,
                color: Theme.of(context).colorScheme.onPrimaryContainer)),
      ),
      if (verified)
        Positioned(
          right: -2,
          bottom: -2,
          child: Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(color: context.c.bg, shape: BoxShape.circle),
            child: Icon(Icons.verified, color: context.c.success, size: size * 0.32),
          ),
        ),
    ]);
  }
}

/// "Step 2 of 3" bar.
class StepBar extends StatelessWidget {
  const StepBar({super.key, required this.step, required this.of, this.label});
  final int step;
  final int of;
  final String? label;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label ?? context.tr('step_of', {'n': step, 'of': of}),
            style: TextStyle(color: context.c.primary, fontWeight: FontWeight.w600, fontSize: 13)),
        const SizedBox(height: 8),
        Row(children: [
          for (var i = 1; i <= of; i++) ...[
            if (i > 1) const SizedBox(width: 6),
            Expanded(
              child: Container(
                height: 4,
                decoration: BoxDecoration(
                    color: i <= step ? context.c.primary : context.c.elevated, borderRadius: BorderRadius.circular(2)),
              ),
            ),
          ],
        ]),
      ]);
}

/// The fixed action area at the bottom of a screen.
class BottomActions extends StatelessWidget {
  const BottomActions({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(color: context.c.bg, border: Border(top: BorderSide(color: context.c.border))),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 8), children[i]],
            ]),
          ),
        ),
      );
}

/// Ticks every second and shows the time left: "11:14:27".
class Countdown extends StatefulWidget {
  const Countdown({super.key, required this.until, this.style, this.endedText});
  final DateTime until;
  final TextStyle? style;
  final String? endedText;
  @override
  State<Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<Countdown> {
  Timer? _t;
  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = widget.until.difference(DateTime.now());
    if (left.isNegative && widget.endedText != null) return Text(widget.endedText!, style: widget.style);
    return Text(clockText(left),
        style: widget.style ??
            const TextStyle(fontSize: 34, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()]));
  }
}

/// Big money line: "Rs 3,580" with " / 40 kg" after it.
class MoneyText extends StatelessWidget {
  const MoneyText(this.amount, {super.key, this.size = 26, this.color, this.per40 = true});
  final num? amount;
  final double size;
  final Color? color;
  final bool per40;
  @override
  Widget build(BuildContext context) => Text.rich(TextSpan(children: [
        TextSpan(text: rs(amount), style: TextStyle(fontSize: size, fontWeight: FontWeight.w700, color: color ?? context.c.text)),
        if (per40)
          TextSpan(text: ' / 40 kg', style: TextStyle(fontSize: size * 0.5, color: context.c.textSecondary)),
      ]));
}

// =====================================================================================================
// Grades and prices
// =====================================================================================================

String gradeName(BuildContext context, String? g) => g == null ? context.tr('not_graded') : context.tr('grade_$g');

String statusText(BuildContext context, String status) => context.tr('status_$status');

String transportText(BuildContext context, String t) => context.tr('transport_$t');

/// Pill "Grade A · 8.8" in the grade's colour, with the DEMO tag when the demo grader graded it.
class GradeBadge extends StatelessWidget {
  const GradeBadge({super.key, required this.grade, this.score, this.big = false, this.demo = false});
  final String? grade;
  final double? score;
  final bool big;
  final bool demo;

  @override
  Widget build(BuildContext context) {
    final col = AppTheme.gradeColor(grade);
    final pill = Container(
      padding: EdgeInsets.symmetric(horizontal: big ? 14 : 8, vertical: big ? 6 : 3),
      decoration: BoxDecoration(
        color: col.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: col.withValues(alpha: 0.6)),
      ),
      child: Text(
        [
          grade == null ? context.tr('not_graded') : context.tr('grade_letter', {'g': AppTheme.gradeLetter(grade)}),
          if (score != null) score!.toStringAsFixed(1),
        ].join(' · '),
        style: TextStyle(color: col, fontWeight: FontWeight.w700, fontSize: big ? 16 : 12),
      ),
    );
    if (!demo) return pill;
    return Row(mainAxisSize: MainAxisSize.min, children: [pill, const SizedBox(width: 4), DemoTag(small: !big)]);
  }
}

/// Large circle with the grade letter (result certificate).
class GradeSeal extends StatelessWidget {
  const GradeSeal({super.key, required this.grade, this.size = 84});
  final String? grade;
  final double size;
  @override
  Widget build(BuildContext context) {
    final col = AppTheme.gradeColor(grade);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: col.withValues(alpha: 0.12),
        border: Border.all(color: col, width: 3),
      ),
      child: Text(AppTheme.gradeLetter(grade), style: TextStyle(color: col, fontSize: size * 0.45, fontWeight: FontWeight.w800)),
    );
  }
}

/// ER-02 / SEC-12: shown with every grade and price.
class ReferenceNotice extends StatelessWidget {
  const ReferenceNotice({super.key});
  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.info_outline, size: 16, color: context.c.textMuted),
        const SizedBox(width: 6),
        Expanded(child: Text(context.tr('note_reference_only'), style: TextStyle(color: context.c.textMuted, fontSize: 12))),
      ]);
}

class FlagChips extends StatelessWidget {
  const FlagChips({super.key, required this.lowConfidence, required this.moldWarning, this.photosDisagree = false,
      this.demo = false});
  final bool lowConfidence;
  final bool moldWarning;
  final bool photosDisagree;
  final bool demo;

  @override
  Widget build(BuildContext context) => Wrap(spacing: 6, runSpacing: 6, children: [
        if (demo) StatusPill(context.tr('flag_demo'), color: context.c.demo, icon: Icons.science_outlined),
        if (moldWarning) StatusPill(context.tr('flag_mold_warning'), color: context.c.danger, icon: Icons.warning_amber),
        if (lowConfidence) StatusPill(context.tr('flag_low_confidence'), color: context.c.warning, icon: Icons.help_outline),
        if (photosDisagree) StatusPill(context.tr('flag_photos_disagree'), color: context.c.textSecondary, icon: Icons.compare),
      ]);
}

/// Price range text: "Rs 2,300 - 2,600" or "Below Rs 1,794".
String priceRangeText(BuildContext context, int? low, int? high) {
  if (high == null) return '-';
  if (low == null) return context.tr('price_below', {'amount': rs(high + 1)});
  return '${rs(low)} - ${number(high)}';
}

// =====================================================================================================
// Language (FR-03) and misc
// =====================================================================================================

/// EN | اردو switch (NFR-05), in the app bar of the sign-in screens and settings.
class LanguageButton extends ConsumerWidget {
  const LanguageButton({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Future<void> set(String lang) async {
      await ref.read(localeProvider.notifier).set(lang);
      if (ref.read(supabaseProvider).auth.currentUser != null) {
        try {
          await ref.read(repoProvider).updateProfile(language: lang); // push texts follow the language
        } catch (_) {}
      }
    }

    Widget seg(String label, String lang) {
      final on = (lang == 'ur') == context.isUrdu;
      return InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: on ? null : () => set(lang),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(color: on ? context.c.primary : Colors.transparent, borderRadius: BorderRadius.circular(16)),
          child: Text(label,
              style: TextStyle(color: on ? Colors.white : context.c.textSecondary, fontWeight: FontWeight.w600, fontSize: 13)),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 12),
      child: Center(
        child: Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
              color: context.c.surface, borderRadius: BorderRadius.circular(20), border: Border.all(color: context.c.border)),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Row(mainAxisSize: MainAxisSize.min, children: [seg('EN', 'en'), seg('اردو', 'ur')]),
          ),
        ),
      ),
    );
  }
}

/// A part of the app that is switched off in phase 1 (see core/features.dart).
class ComingSoonCard extends StatelessWidget {
  const ComingSoonCard({super.key, required this.feature});
  final String feature;

  @override
  Widget build(BuildContext context) => AppCard(
        child: Row(children: [
          Icon(Icons.upcoming_outlined, color: context.c.textSecondary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(feature, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(context.tr('coming_next_phase'), style: TextStyle(color: context.c.textSecondary)),
            ]),
          ),
        ]),
      );
}

/// Bell with the unread count, opens the notifications centre.
class NotificationBell extends ConsumerWidget {
  const NotificationBell({super.key, required this.onTap});
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(unreadCountProvider);
    return IconButton(
      tooltip: context.tr('notifications'),
      onPressed: onTap,
      icon: Badge(
        isLabelVisible: unread > 0,
        backgroundColor: context.c.danger,
        label: Text(unread > 9 ? '9+' : '$unread'),
        child: const Icon(Icons.notifications_none),
      ),
    );
  }
}
