import '../../domain/entities/session_state.dart';
import '../../domain/repositories/session_repository.dart';
import '../api_client.dart';
import '../app_session.dart';

class SessionRepositoryImpl implements SessionRepository {
  const SessionRepositoryImpl(this.api);

  final ApiClient api;

  SessionState _currentState() => SessionState(
        userId: AppSession.userId,
        username: AppSession.username,
        role: AppSession.role,
        isPrimaryAdmin: AppSession.isPrimaryAdmin,
        authenticated: AppSession.userId != null,
      );

  @override
  Future<SessionState> restore() async {
    final token = await api.token();
    if (token == null || token.isEmpty) {
      AppSession.reset();
      await AppSession.clearCachedIdentity();
      return const SessionState.signedOut();
    }

    final online = await AppSession.refresh(api);
    if (!online && AppSession.userId == null) {
      await AppSession.restoreCachedIdentity();
    }
    return _currentState();
  }

  @override
  Future<SessionState> refresh() async {
    final online = await AppSession.refresh(api);
    if (!online && AppSession.userId == null) {
      await AppSession.restoreCachedIdentity();
    }
    return _currentState();
  }

  @override
  Future<void> reset() async {
    AppSession.reset();
    await api.clearToken();
    await AppSession.clearCachedIdentity();
  }
}
