import 'dart:async';

import 'package:carservice_business/core/domain/system_session.dart';
import 'package:carservice_business/core/domain/user.dart';
import 'package:carservice_business/core/services/auth_storage.dart';
import 'package:carservice_business/core/services/network_status.dart';
import 'package:carservice_business/core/services/pending_logout_store.dart';
import 'package:carservice_business/core/services/saved_login_store.dart';
import 'package:carservice_business/core/services/system_session_store.dart';
import 'package:carservice_business/features/auth/presentation/controllers/auth_controller.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/hive_test_setup.dart';

/// Scripted server like the tenant tests': each path answers with the next
/// queued reply and every request is recorded.
class _FakeServer {
  final _replies = <String, List<AuthResponse>>{};
  final calls = <(String, Map<String, dynamic>)>[];
  bool unreachable = false;

  void on(String path, int status, Map<String, dynamic> data) =>
      (_replies[path] ??= []).add(AuthResponse(status, data));

  Future<AuthResponse> call(String path, Map<String, dynamic> body) async {
    calls.add((path, body));
    if (unreachable) {
      throw DioException(requestOptions: RequestOptions(path: path), type: DioExceptionType.connectionError);
    }
    final queue = _replies[path];
    if (queue == null || queue.isEmpty) throw StateError('No scripted reply for $path');
    return queue.removeAt(0);
  }

  Map<String, dynamic> lastBody(String path) => calls.lastWhere((c) => c.$1 == path).$2;
  List<String> get paths => calls.map((c) => c.$1).toList();
}

class _Online implements NetworkStatus {
  @override
  Future<bool> isOnline() async => true;

  @override
  Stream<bool> get changes => const Stream.empty();
}

const _loginReply = {
  'admin': {
    'id': 'a-1',
    'email': 'staff@x.mn',
    'firstName': 'Бат',
    'lastName': 'Болд',
    'kind': 'STAFF',
    'permissions': ['tenants.view', 'tenants.create'],
  },
  'accessToken': 'access-1',
  'refreshToken': 'refresh-1',
};

void main() {
  setUpAll(openTestHiveBoxes);

  late _FakeServer server;
  late AuthController auth;
  late MemorySavedLoginStore saved;

  setUp(() async {
    await SystemSessionStore.clear();
    await Authenticator.clear();
    server = _FakeServer();
    saved = MemorySavedLoginStore();
    auth = AuthController(
      transport: server.call,
      savedLogins: saved,
      pendingLogouts: MemoryPendingLogoutStore(),
      network: _Online(),
    );
  });

  tearDown(() async {
    auth.dispose();
    await SystemSessionStore.clear();
    await Authenticator.clear();
  });

  /// An email the tenant API does not know → the "not registered" card.
  Future<void> toNotRegistered({String email = 'Staff@X.mn'}) async {
    server.on('auth/check-email', 200, {'status': 'not_registered', 'identifier': 'staff@x.mn'});
    auth.identifierCtrl.text = email;
    await auth.checkIdentifier();
    expect(auth.step, LoginStep.notRegistered);
  }

  group('system sign-in from the shared login card', () {
    test('an unknown email can continue as a system admin; the canonical email is sent', () async {
      await toNotRegistered();
      auth.startSystemLogin();
      expect(auth.step, LoginStep.systemPassword);

      server.on('system/auth/login', 200, _loginReply);
      auth.passwordCtrl.text = 'Passw0rd!';
      await auth.loginSystem();

      expect(server.lastBody('system/auth/login'), {'email': 'staff@x.mn', 'password': 'Passw0rd!'});
      expect(auth.authState, AuthState.authorized);
      expect(auth.realm, AuthRealm.system);
      expect(auth.systemSession!.admin.fullName, 'Болд Бат');
      expect(SystemSessionStore.session!.accessToken, 'access-1');
      // Never mixes the realms: no tenant session is created.
      expect(Authenticator.user, isNull);
      expect(auth.passwordCtrl.text, isEmpty, reason: 'password wiped after sign-in');
      expect(auth.errorText, isNull);
    });

    test('a phone number cannot start a system sign-in (system admins have no phone login)', () async {
      server.on('auth/check-email', 200, {'status': 'not_registered', 'identifier': '99112233'});
      auth.identifierCtrl.text = '99112233';
      await auth.checkIdentifier();
      auth.startSystemLogin();
      expect(auth.step, LoginStep.notRegistered);
    });

    test('empty password never hits the server', () async {
      await toNotRegistered();
      auth.startSystemLogin();
      await auth.loginSystem();
      expect(server.paths, ['auth/check-email']);
      expect(auth.errorText, isNotNull);
    });

    test('wrong credentials / deactivated / locked show the server text and stay put', () async {
      await toNotRegistered();
      auth.startSystemLogin();
      for (final (status, error) in [
        (401, 'Имэйл эсвэл нууц үг буруу байна.'),
        (403, 'Таны эрх идэвхгүй байна.'),
        (429, 'Түр түгжигдсэн. 15 минутын дараа дахин оролдоно уу.'),
      ]) {
        server.on('system/auth/login', status, {'error': error});
        auth.passwordCtrl.text = 'nope-nope';
        await auth.loginSystem();
        expect(auth.errorText, error, reason: 'status $status');
        expect(auth.step, LoginStep.systemPassword);
        expect(auth.authState, isNot(AuthState.authorized));
        expect(auth.passwordCtrl.text, isEmpty);
      }
      expect(SystemSessionStore.session, isNull);
    });

    test('a bare 429 (no body) and a 500 get the friendly generic messages', () async {
      await toNotRegistered();
      auth.startSystemLogin();
      server.on('system/auth/login', 429, const {});
      auth.passwordCtrl.text = 'x-password';
      await auth.loginSystem();
      expect(auth.errorText, contains('Хэт олон хүсэлт'));

      server.on('system/auth/login', 500, const {});
      await auth.loginSystem();
      expect(auth.errorText, contains('Серверийн алдаа'));
    });

    test('an unreachable server is a friendly message, not an exception', () async {
      await toNotRegistered();
      auth.startSystemLogin();
      server.unreachable = true;
      auth.passwordCtrl.text = 'x-password';
      await auth.loginSystem();
      expect(auth.errorText, contains('Интернэт'));
      expect(auth.loading, isFalse);
    });

    test('a 200 without tokens is rejected, nothing is stored', () async {
      await toNotRegistered();
      auth.startSystemLogin();
      server.on('system/auth/login', 200, {'admin': _loginReply['admin']});
      auth.passwordCtrl.text = 'x-password';
      await auth.loginSystem();
      expect(auth.authState, isNot(AuthState.authorized));
      expect(SystemSessionStore.session, isNull);
      expect(auth.errorText, isNotNull);
    });

    test('the email is remembered for the next sign-in prefill', () async {
      await toNotRegistered();
      auth.startSystemLogin();
      server.on('system/auth/login', 200, _loginReply);
      auth.passwordCtrl.text = 'Passw0rd!';
      await auth.loginSystem();
      await pumpEventQueue();
      expect((await saved.read())?.email, 'staff@x.mn');
    });

    test('"change" on the system card goes back to the first step', () async {
      await toNotRegistered();
      auth.startSystemLogin();
      auth.resetToIdentifier();
      expect(auth.step, LoginStep.identifier);
    });
  });

  group('restoring and leaving a system session', () {
    SystemSession stored() => SystemSession.tryParse({..._loginReply})!;

    test('loadUser restores a stored system session (no tenant user)', () async {
      SystemSessionStore.session = stored();
      await auth.loadUser();
      expect(auth.authState, AuthState.authorized);
      expect(auth.realm, AuthRealm.system);
      expect(auth.systemSession!.admin.email, 'staff@x.mn');
    });

    test('a tenant session wins and stays in the tenant realm', () async {
      Authenticator.user = User(
        accessToken: 'a',
        refreshToken: 'r',
        id: 'u1',
        email: 'u@x.mn',
        firstName: 'Б',
        lastName: 'Б',
        phone: '99112233',
        isOwner: false,
        tenant: UserTenant('t1', 'Авто'),
      );
      await auth.loadUser();
      expect(auth.realm, AuthRealm.tenant);
      expect(auth.systemSession, isNull);
    });

    test('no session at all → signed out, tenant realm', () async {
      await auth.loadUser();
      expect(auth.authState, AuthState.noLogged);
      expect(auth.realm, AuthRealm.tenant);
    });

    test('logout revokes the system refresh token, clears it and returns to the login card', () async {
      SystemSessionStore.session = stored();
      await auth.loadUser();
      server.on('system/auth/logout', 200, {'ok': true});
      await auth.logout();

      expect(server.calls.single.$1, 'system/auth/logout');
      expect(server.lastBody('system/auth/logout'), {'refreshToken': 'refresh-1'});
      expect(SystemSessionStore.session, isNull);
      expect(auth.authState, AuthState.noLogged);
      expect(auth.realm, AuthRealm.tenant);
      expect(auth.step, LoginStep.identifier);
    });

    test('an offline logout still signs out locally', () async {
      SystemSessionStore.session = stored();
      await auth.loadUser();
      server.unreachable = true;
      await auth.logout();
      expect(SystemSessionStore.session, isNull);
      expect(auth.authState, AuthState.noLogged);
    });

    test('a refresh rejected by the server (interceptor) signs out without another call', () async {
      SystemSessionStore.session = stored();
      await auth.loadUser();
      // What SystemTokenInterceptor does when refresh is rejected.
      await SystemSessionStore.clear();
      SystemSessionStore.onUnauthorized!.call();
      await pumpEventQueue();
      expect(server.calls, isEmpty, reason: 'the tokens are already revoked server-side');
      expect(auth.authState, AuthState.noLogged);
      expect(auth.realm, AuthRealm.tenant);
    });

    test('updateSystemAdmin keeps the tokens and refreshes the permissions', () async {
      SystemSessionStore.session = stored();
      await auth.loadUser();
      var notified = 0;
      auth.addListener(() => notified++);
      auth.updateSystemAdmin(auth.systemSession!.admin.copyWith(permissions: ['tenants.view']));
      expect(SystemSessionStore.session!.admin.permissions, ['tenants.view']);
      expect(SystemSessionStore.session!.refreshToken, 'refresh-1');
      expect(notified, 1);
    });

    test('updateSystemAdmin is a no-op in the tenant realm', () async {
      final admin = stored().admin;
      auth.updateSystemAdmin(admin);
      expect(SystemSessionStore.session, isNull);
    });
  });

  test('a tenant sign-in is unchanged and switches the realm to tenant', () async {
    server.on('auth/check-email', 200, {'status': 'password', 'identifier': '99112233'});
    auth.identifierCtrl.text = '99112233';
    await auth.checkIdentifier();
    server.on('auth/login', 200, {
      'accessToken': 'ta',
      'refreshToken': 'tr',
      'user': {
        'id': 'u1',
        'email': 'u@x.mn',
        'firstName': 'Бат',
        'lastName': 'Болд',
        'phone': 99112233,
        'isOwner': true,
        'branchId': null,
        'role': null,
        'tenant': {'id': 't1', 'name': 'Авто'},
      },
    });
    auth.passwordCtrl.text = 'Passw0rd!';
    await auth.login();
    expect(auth.realm, AuthRealm.tenant);
    expect(auth.systemSession, isNull);
    expect(Authenticator.user!.accessToken, 'ta');
  });
}
