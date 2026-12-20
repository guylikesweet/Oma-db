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
