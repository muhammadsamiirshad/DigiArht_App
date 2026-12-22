import 'package:supabase_flutter/supabase_flutter.dart';

/// Administrator actions (UC-13, UC-14; FR-29, FR-30, FR-33, NFR-10). Each one is a checked database function
/// (supabase/migrations/0008_app_rpc.sql) that confirms the caller is an administrator and writes the
/// append-only action log in the same transaction (SEC-11). Web-safe: no dart:io.
class AdminApi {
  AdminApi(this.supabase);
  final SupabaseClient supabase;

  Future<T> _rpc<T>(String fn, Map<String, dynamic> params) async {
    try {
      return await supabase.rpc(fn, params: params) as T;
    } on PostgrestException catch (e) {
      throw AdminError(e.message.split('\n').first.trim());
    }
  }

  /// SEC-08: identity documents through links that stop working after 5 minutes.
  Future<List<Map<String, dynamic>>> documents(String submissionId) async {
    final s = await supabase.from('verification_submissions').select('document_paths, documents_deleted_at')
        .eq('id', submissionId).maybeSingle();
    if (s == null) throw AdminError('SUBMISSION_NOT_FOUND');
    if (s['documents_deleted_at'] != null) return const [];
    final paths = ((s['document_paths'] as List?) ?? const []).whereType<String>().toList();
    if (paths.isEmpty) return const [];
    try {
      final signed = await supabase.storage.from('agent-docs').createSignedUrls(paths, 300);
      return [
        for (var i = 0; i < signed.length; i++)
          {'name': paths[i].split('/').last.split('-').first, 'url': signed[i].signedUrl},
      ];
    } on StorageException catch (e) {
      throw AdminError('STORAGE: ${e.message}');
    }
  }

  Future<void> review(String submissionId, {required bool approve, String? note}) =>
      _rpc<dynamic>('app_review_submission', {'p_submission': submissionId, 'p_approve': approve, 'p_note': note});

  Future<void> suspend(String userId, {required String reason, required int days}) =>
      _rpc<dynamic>('app_suspend_account', {'p_user': userId, 'p_days': days, 'p_reason': reason});

  Future<void> unsuspend(String userId, {String? reason}) =>
      _rpc<dynamic>('app_lift_suspension', {'p_user': userId, 'p_reason': reason});

  Future<void> addRate({required String market, required int low, required int high, required DateTime date, String? note}) =>
      _rpc<dynamic>('app_add_market_rate', {
        'p_market': market,
        'p_low': low,
        'p_high': high,
        'p_date': '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
        'p_note': note,
      });

  Future<void> setSetting(String key, num value) => _rpc<dynamic>('app_set_setting', {'p_key': key, 'p_value': value});
  Future<void> setTextSetting(String key, String value) =>
      _rpc<dynamic>('app_set_text_setting', {'p_key': key, 'p_value': value});
}

class AdminError implements Exception {
  AdminError(this.code);
  final String code;

  static const _text = {
    'UNAUTHENTICATED': 'Please sign in again.',
    'NOT_ADMIN': 'This account is not an administrator.',
    'ACCOUNT_SUSPENDED': 'This account is suspended.',
    'NOT_PENDING': 'This submission was already reviewed.',
    'SUBMISSION_NOT_FOUND': 'Submission not found.',
    'CANNOT_SUSPEND_SELF': 'You cannot suspend your own account.',
    'USER_NOT_FOUND': 'User not found.',
    'BAD_RATE': 'The rate date cannot be in the future, and low must not be above high.',
    'BAD_INPUT': 'Please check the values (a rejection or suspension needs a reason; settings have allowed ranges).',
    'APPEND_ONLY': 'The action log cannot be changed.',
  };

  @override
  String toString() => _text[code] ?? code;
}
