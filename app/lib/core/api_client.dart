/// An error with a code the app knows how to explain (l10n key err_<code>).
/// Database rules raise their code as the error message (see _fail in supabase/migrations/0002_functions.sql),
/// so Supabase errors are turned into the same codes by errorText().
class ApiException implements Exception {
  ApiException(this.code, [this.detail = const {}, this.status = 0]);
  final String code;
  final Map<String, dynamic> detail;
  final int status;

  @override
  String toString() => 'ApiException($code, $detail)';
}
