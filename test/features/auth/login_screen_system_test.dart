import 'dart:typed_data';

import 'package:carservice_business/app/router.dart';
import 'package:carservice_business/core/domain/system_session.dart';
import 'package:carservice_business/core/domain/user.dart';
import 'package:carservice_business/core/services/auth_storage.dart';
import 'package:carservice_business/core/services/system_session_store.dart';
import 'package:carservice_business/features/auth/presentation/controllers/auth_controller.dart';
import 'package:carservice_business/features/auth/presentation/screens/login_screen.dart';
import 'package:carservice_business/features/system/presentation/screens/system_tenant_list_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:provider/provider.dart';

import '../../fakes/fake_api_backend.dart';
import '../../support/app_harness.dart';
import '../../support/hive_test_setup.dart';

const _admin = SystemAdmin(
  id: 'a1',
  email: 'staff@x.mn',
  firstName: 'Бат',
  lastName: 'Болд',
  kind: 'STAFF',
  permissions: ['tenants.view'],
);

void main() {
  setUpAll(() async {
    await openTestHiveBoxes();
    if (!Hive.isBoxOpen('settings')) {
      await Hive.openBox<String>('settings', bytes: Uint8List(0));
    }
  });

  setUp(() async {
    FakeApiBackend.instance.reset();
    await SystemSessionStore.clear();
    await Authenticator.clear();
  });

  group('login card', () {
    Future<AuthResponse> server(String path, Map<String, dynamic> body) async {
      final identifier = body['identifier'] as String?;
      return switch (path) {
        'auth/check-email' => AuthResponse(200, {
          'status': 'not_registered',
          'identifier': identifier?.toLowerCase(),
        }),
        'system/auth/login' when body['password'] == 'Passw0rd!' => const AuthResponse(200, {
          'admin': {
            'id': 'a1',
            'email': 'staff@x.mn',
            'firstName': 'Бат',
            'lastName': 'Болд',
            'kind': 'STAFF',
            'permissions': ['tenants.view'],
          },
          'accessToken': 'access-1',
          'refreshToken': 'refresh-1',
        }),
        'system/auth/login' => const AuthResponse(401, {'error': 'Имэйл эсвэл нууц үг буруу байна.'}),
        _ => throw StateError(path),
      };
    }

    Future<AuthController> open(WidgetTester tester, String typed, {double width = 390, double height = 740}) async {
      await tester.binding.setSurfaceSize(Size(width, height));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final auth = AuthController(transport: server);
      addTearDown(auth.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(value: auth, child: const MaterialApp(home: LoginScreen())),
      );
      await tester.enterText(find.byKey(const ValueKey('login_identifier_field')), typed);
      await tester.tap(find.text('Үргэлжлүүлэх'));
      await tester.pumpAndSettle();
      return auth;
    }

    for (final width in const [320.0, 390.0]) {
      testWidgets('an unknown email offers "system staff" sign-in, which signs in, at ${width.toInt()}dp', (tester) async {
        // Tall enough that nothing needs scrolling: this test is about the flow.
        final auth = await open(tester, 'Staff@X.mn', width: width, height: 1000);
        expect(find.byKey(const ValueKey('login_not_registered_system')), findsOneWidget);
        expect(find.byKey(const ValueKey('login_not_registered_signup')), findsOneWidget, reason: 'signup stays offered');

        await tester.tap(find.byKey(const ValueKey('login_not_registered_system')));
        await tester.pumpAndSettle();
        expect(auth.step, LoginStep.systemPassword);
        expect(find.byKey(const ValueKey('system_login_password_field')), findsOneWidget);
        expect(find.text('Нууц үг мартсан?'), findsNothing, reason: 'the platform admin resets a staff password');

        // Wrong password: the server's message, stay on the card.
        await tester.enterText(find.byKey(const ValueKey('system_login_password_field')), 'wrong-pass');
        await tester.tap(find.byKey(const ValueKey('system_login_submit')));
        await tester.pumpAndSettle();
        expect(find.text('Имэйл эсвэл нууц үг буруу байна.'), findsOneWidget);
        expect(auth.authState, isNot(AuthState.authorized));

        await tester.enterText(find.byKey(const ValueKey('system_login_password_field')), 'Passw0rd!');
        await tester.tap(find.byKey(const ValueKey('system_login_submit')));
        await tester.pumpAndSettle();
        expect(auth.authState, AuthState.authorized);
        expect(auth.realm, AuthRealm.system);
        expect(tester.takeException(), isNull);
      });
    }

    for (final width in const [320.0, 390.0]) {
      testWidgets('on a short screen the link is reachable by scrolling, at ${width.toInt()}dp', (tester) async {
        final auth = await open(tester, 'staff@x.mn', width: width, height: 640);
        final link = find.byKey(const ValueKey('login_not_registered_system'));
        await tester.ensureVisible(link);
        await tester.pumpAndSettle();
        await tester.tap(link);
        await tester.pumpAndSettle();
        expect(auth.step, LoginStep.systemPassword);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a phone number is never offered the system sign-in', (tester) async {
      await open(tester, '99112233');
      expect(find.byKey(const ValueKey('login_not_registered_system')), findsNothing);
      expect(find.byKey(const ValueKey('login_not_registered_signup')), findsOneWidget);
    });
  });

  group('router realm guard', () {
    testWidgets('a signed-in system admin lands on /system and cannot leave it', (tester) async {
      SystemSessionStore.session = const SystemSession(accessToken: 'a', refreshToken: 'r', admin: _admin);
      final harness = RouterHarness();
      addTearDown(harness.dispose);
      harness.authController.realm = AuthRealm.system;
      harness.authController.setAuthState(AuthState.authorized);

      await tester.pumpWidget(harness.build());
      await tester.pumpAndSettle();
      expect(harness.location, AppRoutes.system);
      expect(find.byType(SystemTenantListScreen), findsOneWidget);

      // Tenant pages, the login page, deep links: all bounce back.
      for (final path in [AppRoutes.overview, AppRoutes.orders, AppRoutes.login, AppRoutes.more, AppRoutes.locked, AppRoutes.consent]) {
        harness.router.go(path);
        await tester.pumpAndSettle();
        expect(harness.location, AppRoutes.system, reason: path);
      }
    });

    testWidgets('a signed-out user is sent to /login, keeping /system as the intended page', (tester) async {
      final harness = RouterHarness();
      addTearDown(harness.dispose);
      harness.authController.setAuthState(AuthState.noLogged);

      await tester.pumpWidget(harness.build());
      await tester.pumpAndSettle();
      harness.router.go(AppRoutes.system);
      await tester.pumpAndSettle();
      expect(harness.location, AppRoutes.login);
    });

    testWidgets('a tenant session never reaches the system realm', (tester) async {
      Authenticator.user = User(
        accessToken: 't',
        refreshToken: 'r',
        id: 'u1',
        email: 'u@x.mn',
        firstName: 'Б',
        lastName: 'Б',
        phone: '99112233',
        isOwner: true,
        tenant: UserTenant('t1', 'Авто'),
      );
      final harness = RouterHarness();
      addTearDown(harness.dispose);
      harness.authController.setAuthState(AuthState.authorized);

      await tester.pumpWidget(harness.build());
      await tester.pumpAndSettle();
      harness.router.go(AppRoutes.system);
      await tester.pumpAndSettle();
      expect(harness.location, isNot(AppRoutes.system));
      expect(find.byType(SystemTenantListScreen), findsNothing);
    });

    testWidgets('signing out of the system realm returns to /login', (tester) async {
      SystemSessionStore.session = const SystemSession(accessToken: 'a', refreshToken: 'r', admin: _admin);
      final harness = RouterHarness();
      addTearDown(harness.dispose);
      harness.authController.realm = AuthRealm.system;
      harness.authController.setAuthState(AuthState.authorized);
      await tester.pumpWidget(harness.build());
      await tester.pumpAndSettle();
      expect(harness.location, AppRoutes.system);

      await SystemSessionStore.clear();
      harness.authController.realm = AuthRealm.tenant;
      harness.authController.setAuthState(AuthState.noLogged);
      await tester.pumpAndSettle();
      expect(harness.location, AppRoutes.login);
    });
  });
}
