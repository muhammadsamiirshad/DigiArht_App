import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../common/widgets.dart';
import 'onboarding.dart';
import 'sign_in_screen.dart';

/// Screen 01: brand, language, and the two ways in: sign in, or make a new account.
class SplashScreen extends ConsumerWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [c.primaryMuted.withValues(alpha: 0.55), c.bg, c.bg],
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Align(alignment: AlignmentDirectional.centerEnd, child: LanguageButton()),
              const Spacer(flex: 2),
              Center(
                child: Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(
                    color: c.primary,
                    borderRadius: BorderRadius.circular(28),
                    boxShadow: [BoxShadow(color: c.primary.withValues(alpha: .4), blurRadius: 32, offset: const Offset(0, 12))],
                  ),
                  child: const Icon(Icons.grass, color: Colors.white, size: 54),
                ),
              ),
              const SizedBox(height: 24),
              Text('DigiArht', textAlign: TextAlign.center, style: Theme.of(context).textTheme.displaySmall),
              const SizedBox(height: 8),
              Text(context.tr('tagline'),
                  textAlign: TextAlign.center, style: TextStyle(color: c.textSecondary, fontSize: 16, height: 1.4)),
              const SizedBox(height: 28),
              Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
                StatusPill(context.tr('feature_ai_grade'), color: c.success, icon: Icons.document_scanner_outlined),
                StatusPill(context.tr('feature_fair_price'), color: c.primary, icon: Icons.price_check),
                StatusPill(context.tr('feature_anonymous_bids'), color: c.warning, icon: Icons.gavel),
              ]),
              const Spacer(flex: 3),
              FilledButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SignInScreen())),
                icon: const Icon(Icons.login),
                label: Text(context.tr('sign_in')),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => RoleSelectScreen(onPicked: (ctx, UserRole r) {
                          Navigator.of(ctx).push(MaterialPageRoute(builder: (_) => SignInScreen(newAccountRole: r)));
                        }))),
                icon: const Icon(Icons.person_add_alt),
                label: Text(context.tr('new_account')),
              ),
              const SizedBox(height: 16),
              Text(context.tr('splash_footer'),
                  textAlign: TextAlign.center, style: TextStyle(color: c.textMuted, fontSize: 12)),
            ]),
          ),
        ),
      ),
    );
  }
}
