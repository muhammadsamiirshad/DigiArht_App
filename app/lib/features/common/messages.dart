import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthException, PostgrestException, StorageException;

import '../../core/api_client.dart';
import '../../core/location.dart';
import '../../core/theme.dart';
import '../../l10n/l10n.dart';
import 'widgets.dart' show IconCircle;

/// Messages to the user: errors turned into text in the user's language, snack bars and the confirm sheet.
/// Exported by widgets.dart, so screens only import that.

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
  if (error is AuthException) return _authErrorText(context, error);
  if (error is StorageException) return context.tr('err_UPLOAD_FAILED');
  final s = error.toString();
  if (s.contains('SocketException') || s.contains('Failed host lookup') || s.contains('ClientException')) {
    return context.tr('err_NETWORK_OFFLINE');
  }
  if (s.contains('duplicate key') && s.contains('device_id')) return context.tr('err_DEVICE_ALREADY_USED');
  return context.tr('err_generic');
}

/// Supabase Auth errors, by their error code first (gotrue "code"), then by the message for older servers.
/// Anything not recognised shows Supabase's own reason, so a setup problem is never hidden behind
/// "Something went wrong".
String _authErrorText(BuildContext context, AuthException e) {
  final code = e.code ?? '';
  final m = e.message.toLowerCase();
  switch (code) {
    case 'invalid_credentials':
      return context.tr('err_AUTH_BAD_LOGIN');
    case 'user_already_exists':
    case 'email_exists':
      return context.tr('err_AUTH_EMAIL_TAKEN');
    case 'phone_exists':
      return context.tr('err_AUTH_PHONE_TAKEN');
    case 'email_not_confirmed':
      return context.tr('err_AUTH_EMAIL_NOT_CONFIRMED');
    case 'over_request_rate_limit':
    case 'over_email_send_rate_limit':
    case 'over_sms_send_rate_limit':
      return context.tr('err_AUTH_RATE_LIMIT');
    case 'email_address_not_authorized':
      return context.tr('err_AUTH_EMAIL_NOT_AUTHORIZED');
    case 'email_address_invalid':
    case 'validation_failed':
      return context.tr('err_AUTH_EMAIL_INVALID');
    case 'weak_password':
      return context.tr('err_AUTH_WEAK_PASSWORD');
    case 'signup_disabled':
    case 'email_provider_disabled':
      return context.tr('err_AUTH_SIGNUP_OFF');
    case 'phone_provider_disabled':
      return context.tr('err_AUTH_PHONE_DISABLED');
    case 'sms_send_failed':
      return context.tr('err_AUTH_SMS_FAILED');
    case 'otp_expired':
      return context.tr('otp_wrong');
  }
  if (m.contains('invalid login')) return context.tr('err_AUTH_BAD_LOGIN');
  if (m.contains('already registered') || m.contains('already been registered')) return context.tr('err_AUTH_EMAIL_TAKEN');
  if (m.contains('not confirmed')) return context.tr('err_AUTH_EMAIL_NOT_CONFIRMED');
  if (m.contains('rate limit') || m.contains('security purposes')) return context.tr('err_AUTH_RATE_LIMIT');
  if (m.contains('not authorized')) return context.tr('err_AUTH_EMAIL_NOT_AUTHORIZED');
  if (m.contains('signups not allowed') || m.contains('signup is disabled')) return context.tr('err_AUTH_SIGNUP_OFF');
  if (m.contains('sending') && (m.contains('sms') || m.contains('otp') || m.contains('provider'))) {
    return context.tr('err_AUTH_SMS_FAILED');                   // the SMS could not be sent: not a wrong code
  }
  if (m.contains('phone') && m.contains('provider')) return context.tr('err_AUTH_PHONE_DISABLED');
  if (m.contains('expired or is invalid') || m.contains('invalid otp') || m.contains('token has expired')) {
    return context.tr('otp_wrong');
  }
  if (m.contains('email') && m.contains('invalid')) return context.tr('err_AUTH_EMAIL_INVALID');
  if (m.contains('password')) return context.tr('err_AUTH_WEAK_PASSWORD');
  return context.tr('err_AUTH_OTHER', {'detail': e.message});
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
