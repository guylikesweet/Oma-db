import 'api_client.dart';

/// In-memory cache of the signed-in user's role. A cached identity is retained
/// during temporary network failures, but never after the server rejects the
/// bearer token: a 401 is authoritative evidence that this session is invalid.
class AppSession {
  AppSession._();

  static int? userId;
  static String username = '';
  static String role = 'staff';
  static bool isPrimaryAdmin = false;

  static bool get isAdmin => role == 'admin';

  static String formatUsername(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return '';
    return '${trimmed[0].toUpperCase()}${trimmed.substring(1)}';
  }

  static String get displayUsername => formatUsername(username);

  static Future<void> refresh(ApiClient api) async {
    try {
      final me = await api.me();
      userId = int.tryParse('${me['id'] ?? ''}');
      username = '${me['username'] ?? ''}';
      role = '${me['role'] ?? 'staff'}';
      isPrimaryAdmin = me['is_primary_admin'] == true;
    } on ApiException catch (error) {
      if (error.statusCode == 401) {
        reset();
        await api.clearToken();
      }
      // Keep the cached identity only for non-authentication failures.
    } catch (_) {
      // Network/server outage: preserve the cached identity temporarily.
    }
  }

  static void reset() {
    userId = null;
    username = '';
    role = 'staff';
    isPrimaryAdmin = false;
  }
}
