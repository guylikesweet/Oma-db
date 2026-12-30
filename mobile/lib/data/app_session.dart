import 'api_client.dart';
import 'local_database.dart';

/// In-memory identity cache backed by the encrypted local workspace. A cached
/// identity is usable for offline startup only while a saved bearer token
/// exists; a server 401 clears both the token and cached identity.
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

  static Future<bool> refresh(ApiClient api) async {
    try {
      final me = await api.me();
      return applyVerifiedIdentity(me);
    } on ApiException catch (error) {
      if (error.statusCode == 401) {
        reset();
        await api.clearToken();
        await clearCachedIdentity();
      }
      // A transient error preserves the in-memory identity and encrypted
      // cached identity for offline startup.
      return false;
    } catch (_) {
      return false;
    }
  }

  static bool applyVerifiedIdentity(Map<String, dynamic> me) {
    final verifiedId = int.tryParse('${me['id'] ?? ''}');
    final verifiedUsername = '${me['username'] ?? ''}';
    if (verifiedId == null || verifiedId <= 0 || verifiedUsername.isEmpty) return false;
    userId = verifiedId;
    username = verifiedUsername;
    role = '${me['role'] ?? 'staff'}';
    isPrimaryAdmin = me['is_primary_admin'] == true;
    return true;
  }

  static Future<bool> restoreCachedIdentity({
    Future<String?> Function(String key)? readMeta,
  }) async {
    try {
      final local = readMeta == null ? LocalDatabase.instance : null;
      if (local != null && !local.isEncryptedAtRest) return false;
      final read = readMeta ?? local!.getMeta;
      final rawId = await read('cached_user_id');
      final cachedId = int.tryParse(rawId ?? '');
      final cachedUsername = await read('cached_username');
      if (cachedId == null || cachedId <= 0 || cachedUsername == null || cachedUsername.isEmpty) {
        return false;
      }
      userId = cachedId;
      username = cachedUsername;
      role = (await read('cached_role')) ?? 'staff';
      isPrimaryAdmin = (await read('cached_primary_admin')) == 'true';
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Persist only after the account-scope guard confirms this identity owns the
  /// local workspace. This prevents a newly signed-in account from replacing
  /// the cached identity while another account still has queued work.
  static Future<void> persistCachedIdentity({
    Future<void> Function(String key, String value)? writeMeta,
  }) async {
    final id = userId;
    if (id == null || id <= 0 || username.isEmpty) return;
    final local = writeMeta == null ? LocalDatabase.instance : null;
    if (local != null && !local.isEncryptedAtRest) return;
    final write = writeMeta ?? local!.setMeta;
    await write('cached_user_id', '$id');
    await write('cached_username', username);
    await write('cached_role', role);
    await write('cached_primary_admin', '$isPrimaryAdmin');
  }

  static Future<void> clearCachedIdentity({
    Future<void> Function(String key)? removeMeta,
  }) async {
    try {
      final remove = removeMeta ?? LocalDatabase.instance.removeMeta;
      await remove('cached_user_id');
      await remove('cached_username');
      await remove('cached_role');
      await remove('cached_primary_admin');
    } catch (_) {
      // Cache cleanup must not hide the primary authentication result.
    }
  }

  static void reset() {
    userId = null;
    username = '';
    role = 'staff';
    isPrimaryAdmin = false;
  }
}
