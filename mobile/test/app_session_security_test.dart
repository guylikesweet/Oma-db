import 'package:flutter_test/flutter_test.dart';

import '../lib/data/api_client.dart';
import '../lib/data/app_session.dart';

class _FakeApiClient extends ApiClient {
  _FakeApiClient(this.failure);

  final Object? failure;
  bool tokenCleared = false;

  @override
  Future<Map<String, dynamic>> me() async {
    if (failure != null) throw failure!;
    return {
      'id': 7,
      'username': 'owner',
      'role': 'admin',
      'is_primary_admin': true,
    };
  }

  @override
  Future<void> clearToken() async {
    tokenCleared = true;
  }
}

void main() {
  setUp(AppSession.reset);

  test('accepted session refreshes cached identity and role', () async {
    await AppSession.refresh(_FakeApiClient(null));
    expect(AppSession.userId, 7);
    expect(AppSession.username, 'owner');
    expect(AppSession.isAdmin, isTrue);
    expect(AppSession.isPrimaryAdmin, isTrue);
  });

  test('server 401 clears cached identity and bearer token', () async {
    AppSession.userId = 7;
    AppSession.username = 'owner';
    AppSession.role = 'admin';
    AppSession.isPrimaryAdmin = true;
    final api = _FakeApiClient(ApiException(401, 'Session expired'));

    await AppSession.refresh(api);

    expect(api.tokenCleared, isTrue);
    expect(AppSession.userId, isNull);
    expect(AppSession.username, isEmpty);
    expect(AppSession.role, 'staff');
    expect(AppSession.isPrimaryAdmin, isFalse);
  });

  test('a saved identity restores an authenticated offline session', () async {
    AppSession.reset();
    final cache = <String, String>{
      'cached_user_id': '42',
      'cached_username': 'omaAdmin',
      'cached_role': 'admin',
      'cached_primary_admin': 'true',
    };

    final restored = await AppSession.restoreCachedIdentity(
      readMeta: (key) async => cache[key],
    );

    expect(restored, isTrue);
    expect(AppSession.userId, 42);
    expect(AppSession.displayUsername, 'OmaAdmin');
    expect(AppSession.isAdmin, isTrue);
    expect(AppSession.isPrimaryAdmin, isTrue);
  });

  test('an incomplete cached identity cannot authenticate offline', () async {
    AppSession.reset();
    final restored = await AppSession.restoreCachedIdentity(
      readMeta: (key) async => key == 'cached_username' ? 'staff' : null,
    );
    expect(restored, isFalse);
    expect(AppSession.userId, isNull);
  });

  test('temporary server error preserves cached identity', () async {
    AppSession.userId = 7;
    AppSession.username = 'owner';
    AppSession.role = 'admin';
    final api = _FakeApiClient(ApiException(503, 'Temporarily unavailable'));

    await AppSession.refresh(api);

    expect(api.tokenCleared, isFalse);
    expect(AppSession.userId, 7);
    expect(AppSession.isAdmin, isTrue);
  });
}
