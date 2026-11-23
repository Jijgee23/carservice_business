import 'package:carservice_business/core/domain/system_session.dart';
import 'package:carservice_business/core/errors/app_error.dart';
import 'package:carservice_business/features/system/domain/system_models.dart';
import 'package:carservice_business/features/system/presentation/screens/system_password_screen.dart';
import 'package:carservice_business/features/system/presentation/screens/system_tenant_detail_screen.dart';
import 'package:carservice_business/features/system/presentation/screens/system_tenant_form_screen.dart';
import 'package:carservice_business/features/system/presentation/screens/system_tenant_list_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:latlong2/latlong.dart';

import '../../fakes/fake_system_repository.dart';

const _viewOnly = SystemAdmin(
  id: 'a2',
  email: 'viewer@x.mn',
  firstName: 'Нямаа',
  lastName: 'Ганбат',
  kind: 'STAFF',
  permissions: [SystemPermission.tenantsView],
);

Future<void> _pump(WidgetTester tester, Widget screen, {Size size = const Size(390, 800)}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(GetMaterialApp(home: screen));
  await tester.pumpAndSettle();
}

/// Toasts schedule a 3 s de-dupe timer; flush it so no timer outlives the test.
Future<void> _flushToasts(WidgetTester tester) => tester.pump(const Duration(seconds: 4));

void main() {
  group('list screen', () {
    testWidgets('shows tenants with their state pills and the register button', (tester) async {
      final repo = FakeSystemRepository(
        pages: [
          [
            summary('t1', name: 'Төв Авто'),
            summary('t2', name: 'Хаасан Авто', suspended: true),
            summary('t3', name: 'Шинэ Авто', ownerActivated: false, isTest: true),
          ],
        ],
      );
      await _pump(tester, SystemTenantListScreen(repository: repo, admin: repo.admin));

      expect(find.text('Төв Авто'), findsOneWidget);
      expect(find.text('Түр хаасан'), findsWidgets);
      expect(find.text('Эзэн идэвхжээгүй'), findsOneWidget);
      expect(find.text('Тест'), findsOneWidget);
      expect(find.byKey(const ValueKey('system_tenant_create')), findsOneWidget);
      expect(find.text('Нийт 3 харилцагч'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no create permission → no register button', (tester) async {
      final repo = FakeSystemRepository(pages: [[summary('t1')]]);
      await _pump(tester, SystemTenantListScreen(repository: repo, admin: _viewOnly));
      expect(find.byKey(const ValueKey('system_tenant_create')), findsNothing);
      expect(find.text('Төв Авто'), findsOneWidget);
    });

    testWidgets('a status pill and the search box query the server', (tester) async {
      final repo = FakeSystemRepository(pages: [[summary('t1')]]);
      await _pump(tester, SystemTenantListScreen(repository: repo, admin: repo.admin));

      await tester.tap(find.byKey(const ValueKey('system_filter_suspended')));
      await tester.pumpAndSettle();
      expect(repo.listCalls.last.status, SystemTenantStatus.suspended);

      await tester.enterText(find.byType(TextField).first, 'авто');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(repo.listCalls.last.query, 'авто');
      expect(repo.listCalls.last.page, 1);
    });

    testWidgets('an empty filtered result says so', (tester) async {
      final repo = FakeSystemRepository(pages: []);
      await _pump(tester, SystemTenantListScreen(repository: repo, admin: repo.admin));
      expect(find.text('Харилцагч бүртгэгдээгүй байна'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('system_filter_active')));
      await tester.pumpAndSettle();
      expect(find.text('Хайлтад тохирох харилцагч олдсонгүй'), findsOneWidget);
    });

    testWidgets('a failed first load shows an error with retry', (tester) async {
      final repo = FakeSystemRepository(pages: [[summary('t1')]])..listError = appError('Холболт байхгүй', kind: ErrorKind.network);
      await _pump(tester, SystemTenantListScreen(repository: repo, admin: repo.admin));
      expect(find.text('Төв Авто'), findsNothing);
      repo.listError = null;
      await tester.tap(find.textContaining('Дахин'));
      await tester.pumpAndSettle();
      expect(find.text('Төв Авто'), findsOneWidget);
    });

    testWidgets('tapping a row opens the detail screen', (tester) async {
      final repo = FakeSystemRepository(pages: [[summary('t1')]], tenant: detail('t1', name: 'Дэлгэрэнгүй Авто'));
      await _pump(tester, SystemTenantListScreen(repository: repo, admin: repo.admin));
      await tester.tap(find.byKey(const ValueKey('system_tenant_t1')));
      await tester.pumpAndSettle();
      expect(find.text('Дэлгэрэнгүй Авто'), findsWidgets);
      expect(find.text('Эзэн'.toUpperCase()), findsOneWidget);
    });

    testWidgets('the account sheet lists my permissions and offers password + sign-out', (tester) async {
      final repo = FakeSystemRepository(pages: [[summary('t1')]]);
      await _pump(tester, SystemTenantListScreen(repository: repo, admin: _viewOnly));
      await tester.tap(find.byKey(const ValueKey('system_account')));
      await tester.pumpAndSettle();
      expect(find.text('Ганбат Нямаа'), findsOneWidget);
      expect(find.text('viewer@x.mn'), findsOneWidget);
      expect(find.text('System ажилтан'), findsOneWidget);
      expect(find.text('Харилцагч харах'), findsOneWidget);
      expect(find.text('Харилцагч бүртгэх'), findsNothing, reason: 'not granted');
      expect(find.byKey(const ValueKey('system_change_password')), findsOneWidget);
      expect(find.byKey(const ValueKey('system_logout')), findsOneWidget);
    });
  });

  group('detail screen', () {
    testWidgets('shows contact, owner, branch and overview — and nothing financial', (tester) async {
      final repo = FakeSystemRepository(tenant: detail('t1'));
      await _pump(tester, SystemTenantDetailScreen(tenantId: 't1', repository: repo, admin: repo.admin));
      expect(find.text('Төв Авто'), findsWidgets);
      expect(find.text('99112233'), findsWidgets);
      expect(find.text('Улаанбаатар, Баянзүрх, 6-р хороо, Өнөр 12'), findsOneWidget);
      expect(find.text('Нэвтрэх эрх идэвхжсэн'), findsOneWidget);
      expect(find.textContaining('Орлого'), findsNothing);
      expect(find.textContaining('Зээл'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a not-yet-activated owner gets the SMS-code action (edit permission)', (tester) async {
      final repo = FakeSystemRepository(tenant: detail('t1', ownerActivated: false));
      await _pump(tester, SystemTenantDetailScreen(tenantId: 't1', repository: repo, admin: repo.admin));
      expect(find.text('Нууц үг тохируулаагүй'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('system_send_activation_code')));
      await tester.pumpAndSettle();
      expect(repo.codeSent, ['t1']);
      await _flushToasts(tester);
    });

    testWidgets('without edit/suspend permission: no edit, no SMS code, no suspend', (tester) async {
      final repo = FakeSystemRepository(tenant: detail('t1', ownerActivated: false));
      await _pump(tester, SystemTenantDetailScreen(tenantId: 't1', repository: repo, admin: _viewOnly));
      expect(find.byKey(const ValueKey('system_tenant_edit')), findsNothing);
      expect(find.byKey(const ValueKey('system_send_activation_code')), findsNothing);
      expect(find.byKey(const ValueKey('system_tenant_suspend')), findsNothing);
      expect(find.byKey(const ValueKey('system_tenant_activate')), findsNothing);
    });

    testWidgets('suspend asks first; confirming suspends and flips the button to "reopen"', (tester) async {
      final repo = FakeSystemRepository(tenant: detail('t1'));
      await _pump(tester, SystemTenantDetailScreen(tenantId: 't1', repository: repo, admin: repo.admin));

      await tester.tap(find.byKey(const ValueKey('system_tenant_suspend')));
      await tester.pumpAndSettle();
      expect(find.textContaining('түр хаах уу?'), findsOneWidget);
      expect(repo.statusCalls, isEmpty, reason: 'nothing happens before the confirmation');

      await tester.tap(find.text('Хаах').last);
      await tester.pumpAndSettle();
      expect(repo.statusCalls, ['suspend']);
      expect(find.byKey(const ValueKey('system_tenant_activate')), findsOneWidget);
      expect(find.text('Түр хаасан'), findsOneWidget);
      await _flushToasts(tester);
    });

    testWidgets('cancelling the confirmation changes nothing', (tester) async {
      final repo = FakeSystemRepository(tenant: detail('t1'));
      await _pump(tester, SystemTenantDetailScreen(tenantId: 't1', repository: repo, admin: repo.admin));
      await tester.tap(find.byKey(const ValueKey('system_tenant_suspend')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Болих'));
      await tester.pumpAndSettle();
      expect(repo.statusCalls, isEmpty);
    });

    testWidgets('not found shows the error view', (tester) async {
      final repo = FakeSystemRepository()..getError = appError('Олдсонгүй', kind: ErrorKind.notFound, status: 404);
      await _pump(tester, SystemTenantDetailScreen(tenantId: 'x', repository: repo, admin: repo.admin));
      expect(find.text('Эзэн'.toUpperCase()), findsNothing);
    });
  });

  group('form screen', () {
    Future<LatLng?> pick(BuildContext context, LatLng? initial) async => const LatLng(47.9185, 106.9177);

    testWidgets('create: an organisation regno asks for the owner name; a person regno does not', (tester) async {
      final repo = FakeSystemRepository();
      await _pump(tester, SystemTenantFormScreen(repository: repo, pickLocation: pick));
      expect(find.byKey(const ValueKey('system_field_owner')), findsOneWidget);
      expect(find.byKey(const ValueKey('system_field_phone2')), findsNothing, reason: 'edit-only');

      await tester.enterText(find.byKey(const ValueKey('system_field_regno')), 'ҮҮ99993333');
      await tester.pump();
      expect(find.byKey(const ValueKey('system_field_owner')), findsNothing);
      expect(find.text('Овог нэр'), findsOneWidget);
    });

    testWidgets('create: submitting an empty form shows the field errors and sends nothing', (tester) async {
      final repo = FakeSystemRepository();
      await _pump(tester, SystemTenantFormScreen(repository: repo, pickLocation: pick));
      await tester.tap(find.byKey(const ValueKey('system_form_submit')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Регистр буруу'), findsOneWidget);
      expect(find.text('Газрын зураг дээр байршлаа тэмдэглэнэ үү.'), findsOneWidget);
      expect(repo.registered, isEmpty);
    });

    testWidgets('create: a valid form registers and then offers to text the owner', (tester) async {
      final repo = FakeSystemRepository();
      await _pump(tester, SystemTenantFormScreen(repository: repo, pickLocation: pick));

      await tester.enterText(find.byKey(const ValueKey('system_field_regno')), '1234567');
      await tester.enterText(find.byKey(const ValueKey('system_field_name')), 'Шинэ Авто ХХК');
      await tester.enterText(find.byKey(const ValueKey('system_field_owner')), 'Дорж Бат');
      await tester.enterText(find.byKey(const ValueKey('system_field_phone')), '99112233');
      await tester.tap(find.byKey(const ValueKey('system_pick_location')));
      await tester.pumpAndSettle();
      expect(find.text('Байршил сонгогдсон'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('system_form_submit')));
      await tester.pumpAndSettle();
      expect(repo.registered.single.orgName, 'Шинэ Авто ХХК');
      expect(repo.registered.single.toJson().containsKey('password'), isFalse);
      expect(find.text('Эзэнд идэвхжүүлэх код илгээх үү?'), findsOneWidget);

      // Confirming sends the SMS code to the NEW tenant.
      await tester.tap(find.text('Илгээх'));
      await tester.pumpAndSettle();
      expect(repo.codeSent, ['new1']);
      await _flushToasts(tester);
    });

    testWidgets('create: "later" still keeps the registration (no SMS sent)', (tester) async {
      final repo = FakeSystemRepository();
      await _pump(tester, SystemTenantFormScreen(repository: repo, pickLocation: pick));
      await tester.enterText(find.byKey(const ValueKey('system_field_regno')), '1234567');
      await tester.enterText(find.byKey(const ValueKey('system_field_name')), 'Шинэ Авто ХХК');
      await tester.enterText(find.byKey(const ValueKey('system_field_owner')), 'Дорж Бат');
      await tester.enterText(find.byKey(const ValueKey('system_field_phone')), '99112233');
      await tester.tap(find.byKey(const ValueKey('system_pick_location')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('system_form_submit')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Дараа'));
      await tester.pumpAndSettle();
      expect(repo.registered, hasLength(1));
      expect(repo.codeSent, isEmpty);
      await _flushToasts(tester);
    });

    testWidgets('create: server conflicts show on the fields', (tester) async {
      final repo = FakeSystemRepository()
        ..registerError = appError(
          'Энэ регистр бүртгэлтэй.',
          status: 409,
          code: SystemErrorCodes.conflict,
          fields: {'registerNumber': 'Энэ регистр өөр байгууллагад бүртгэлтэй.'},
        );
      await _pump(tester, SystemTenantFormScreen(repository: repo, pickLocation: pick));
      await tester.enterText(find.byKey(const ValueKey('system_field_regno')), '1234567');
      await tester.enterText(find.byKey(const ValueKey('system_field_name')), 'Шинэ Авто ХХК');
      await tester.enterText(find.byKey(const ValueKey('system_field_owner')), 'Дорж Бат');
      await tester.enterText(find.byKey(const ValueKey('system_field_phone')), '99112233');
      await tester.tap(find.byKey(const ValueKey('system_pick_location')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('system_form_submit')));
      await tester.pumpAndSettle();
      expect(find.text('Энэ регистр өөр байгууллагад бүртгэлтэй.'), findsOneWidget);
      expect(find.text('Эзэнд идэвхжүүлэх код илгээх үү?'), findsNothing);
    });

    testWidgets('edit: starts from the current data, saves only the change', (tester) async {
      final repo = FakeSystemRepository(tenant: detail('t1'));
      await _pump(tester, SystemTenantFormScreen(repository: repo, existing: detail('t1'), pickLocation: pick));
      expect(find.byKey(const ValueKey('system_field_owner')), findsNothing, reason: 'owner login data is not editable');
      expect(find.byKey(const ValueKey('system_field_phone2')), findsOneWidget);
      expect(find.byKey(const ValueKey('system_field_online_booking')), findsOneWidget);
      expect(find.textContaining('эзэн өөрөө профайлаасаа'), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('system_field_name')), 'Засагдсан Авто');
      await tester.tap(find.byKey(const ValueKey('system_form_submit')));
      await tester.pumpAndSettle();
      expect(repo.patches.single, {'name': 'Засагдсан Авто'});
    });

    testWidgets('edit: a plan that cannot take online booking shows the server message', (tester) async {
      final repo = FakeSystemRepository(tenant: detail('t1'))
        ..updateError = appError(
          'Энэ байгууллагын багц онлайн цаг захиалгыг дэмжихгүй байна.',
          status: 403,
          code: SystemErrorCodes.plan,
          kind: ErrorKind.forbidden,
        );
      await _pump(tester, SystemTenantFormScreen(repository: repo, existing: detail('t1'), pickLocation: pick));
      await tester.tap(find.byKey(const ValueKey('system_field_online_booking')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('system_form_submit')));
      await tester.pumpAndSettle();
      expect(find.textContaining('багц онлайн цаг захиалгыг дэмжихгүй'), findsOneWidget);
    });

    for (final width in const [320.0, 390.0]) {
      testWidgets('no overflow at ${width.toInt()}dp (create + edit)', (tester) async {
        final repo = FakeSystemRepository();
        await _pump(tester, SystemTenantFormScreen(repository: repo, pickLocation: pick), size: Size(width, 700));
        expect(tester.takeException(), isNull);
        await _pump(tester, SystemTenantFormScreen(repository: repo, existing: detail('t1'), pickLocation: pick), size: Size(width, 700));
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('password screen', () {
    testWidgets('mismatching confirmation is flagged and nothing is sent', (tester) async {
      final repo = FakeSystemRepository();
      await _pump(tester, SystemPasswordScreen(repository: repo));
      await tester.enterText(find.byKey(const ValueKey('system_password_current')), 'oldpassword');
      await tester.enterText(find.byKey(const ValueKey('system_password_new')), 'brand-new-pass');
      await tester.enterText(find.byKey(const ValueKey('system_password_confirm')), 'different-pass');
      await tester.tap(find.byKey(const ValueKey('system_password_submit')));
      await tester.pumpAndSettle();
      expect(find.text('Нууц үг таарахгүй байна.'), findsOneWidget);
      expect(repo.passwordChanges, isEmpty);
    });

    testWidgets('fields are masked; the eye reveals them', (tester) async {
      final repo = FakeSystemRepository();
      await _pump(tester, SystemPasswordScreen(repository: repo));
      EditableText field(String key) =>
          tester.widget<EditableText>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(EditableText)));
      expect(field('system_password_new').obscureText, isTrue);
      await tester.tap(find.byTooltip('Нууц үг харуулах'));
      await tester.pump();
      expect(field('system_password_new').obscureText, isFalse);
    });

    testWidgets('a valid change is sent', (tester) async {
      final repo = FakeSystemRepository();
      await _pump(tester, SystemPasswordScreen(repository: repo));
      await tester.enterText(find.byKey(const ValueKey('system_password_current')), 'oldpassword');
      await tester.enterText(find.byKey(const ValueKey('system_password_new')), 'brand-new-pass');
      await tester.enterText(find.byKey(const ValueKey('system_password_confirm')), 'brand-new-pass');
      await tester.tap(find.byKey(const ValueKey('system_password_submit')));
      await tester.pumpAndSettle();
      expect(repo.passwordChanges.single, (current: 'oldpassword', next: 'brand-new-pass'));
      await _flushToasts(tester);
    });
  });
}
