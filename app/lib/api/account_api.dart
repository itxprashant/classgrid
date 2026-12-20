import 'api_client.dart';

/// Account-level operations for the signed-in user.
class AccountApi {
  AccountApi(this._client);

  final ApiClient _client;

  /// Permanently deletes the signed-in user's ClassGrid data.
  ///
  /// The backend needs the literal `DELETE` confirmation token so an
  /// accidental request cannot wipe an account.
  Future<void> deleteAccount() async {
    await _client.requestJson(
      '/api/me',
      method: 'DELETE',
      body: {'confirm': 'DELETE'},
    );
  }
}

/// Human-readable message for a delete failure code.
String accountDeleteErrorMessage(ApiException e) {
  switch (e.code) {
    case 'not_authenticated':
      return 'Your session expired. Sign in again and retry.';
    case 'confirmation_required':
      return 'Type DELETE to confirm.';
    case 'missing_kerberos':
      return 'This account has no kerberos id attached, so there is nothing to delete.';
    case 'database_unavailable':
      return 'The server cannot reach its database right now. Try again shortly.';
    default:
      return 'Could not delete your account. Try again, or email prashant@devclub.in.';
  }
}
