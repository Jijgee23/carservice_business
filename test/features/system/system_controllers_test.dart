import 'dart:async';

import 'package:carservice_business/core/errors/app_error.dart';
import 'package:carservice_business/core/utils/async_value.dart';
import 'package:carservice_business/core/utils/result.dart';
import 'package:carservice_business/features/system/domain/system_models.dart';
import 'package:carservice_business/features/system/presentation/controllers/system_password_controller.dart';
import 'package:carservice_business/features/system/presentation/controllers/system_tenant_detail_controller.dart';
import 'package:carservice_business/features/system/presentation/controllers/system_tenant_form_controller.dart';
import 'package:carservice_business/features/system/presentation/controllers/system_tenant_list_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fakes/fake_system_repository.dart';

void main() {
  group('SystemTenantListController', () {
    late FakeSystemRepository repo;
    late SystemTenantListController c;

    setUp(() {
      repo = FakeSystemRepository(
        pages: [
          [summary('t1'), summary('t2')],
          [summary('t3')],
        ],
      );
      c = SystemTenantListController(repo: repo, pageSize: 2);
    });

    tearDown(() => c.dispose());

    test('load fills the first page and knows there is more', () async {
      await c.load();
      expect(c.tenants.map((t) => t.id), ['t1', 't2']);
      expect(c.hasNext, isTrue);
      expect(c.total, 3);
    });

    test('loadMore appends, then stops at the last page', () async {
      await c.load();
      await c.loadMore();
      expect(c.tenants.map((t) => t.id), ['t1', 't2', 't3']);
      expect(c.hasNext, isFalse);
      await c.loadMore();
      expect(repo.listCalls.map((l) => l.page), [1, 2], reason: 'no third request');
    });

    test('loadMore never double-appends a tenant that shifted between pages', () async {
      repo.pages = [
        [summary('t1'), summary('t2')],
        [summary('t2'), summary('t3')],
      ];
      await c.load();
      await c.loadMore();
      expect(c.tenants.map((t) => t.id), ['t1', 't2', 't3']);
    });

    test('a failed first load is an error; a failed reload keeps the rows', () async {
      repo.listError = appError('Холболт байхгүй', kind: ErrorKind.network);
      await c.load();
      expect(c.state, isA<AsyncError<List<SystemTenantSummary>>>());

      repo.listError = null;
      await c.load();
      expect(c.tenants, hasLength(2));
      repo.listError = appError('boom', kind: ErrorKind.server);
      await c.load();
      expect(c.tenants, hasLength(2), reason: 'stale rows beat an empty error screen');
    });

    test('a failed loadMore is reported but the rows stay and it can be retried', () async {
      await c.load();
      repo.listError = appError('boom', kind: ErrorKind.server);
      await c.loadMore();
      expect(c.loadMoreError, isNotNull);
      expect(c.tenants, hasLength(2));
      repo.listError = null;
      await c.loadMore();
      expect(c.loadMoreError, isNull);
      expect(c.tenants, hasLength(3));
    });

    test('query and status go to the server and restart from page 1', () async {
      await c.load();
      await c.loadMore();
      await c.setQuery('  авто ');
      await c.setStatus(SystemTenantStatus.suspended);
      expect(repo.listCalls.last, (query: 'авто', status: SystemTenantStatus.suspended, page: 1));
      expect(c.activeFilters, 1);
    });

    test('setting the same query / status again is free', () async {
      await c.load();
      await c.setQuery('');
      await c.setStatus(null);
      expect(repo.listCalls, hasLength(1));
    });

    test('a slow answer for an OLD query never overwrites the newer one', () async {
      await c.load();
      final slow = Completer<void>();
      repo.holdList = slow;
      repo.pages = [
        [summary('old')],
      ];
      final first = c.setQuery('a'); // parked
      repo.holdList = null;
      repo.pages = [
        [summary('fresh')],
      ];
      await c.setQuery('ab');
      slow.complete();
      await first;
      expect(c.tenants.map((t) => t.id), ['fresh']);
    });

    test('applyDetail updates the row in place (no reload)', () async {
      await c.load();
      c.applyDetail(detail('t2', name: 'Шинэ нэр', suspended: true));
      final row = c.tenants.firstWhere((t) => t.id == 't2');
      expect(row.name, 'Шинэ нэр');
      expect(row.suspended, isTrue);
      expect(c.tenants.map((t) => t.id), ['t1', 't2'], reason: 'order and size unchanged');
      c.applyDetail(detail('unknown'));
      expect(c.tenants, hasLength(2));
      expect(repo.listCalls, hasLength(1));
    });
  });

  group('SystemTenantDetailController', () {
    late FakeSystemRepository repo;
    late SystemTenantDetailController c;

    setUp(() {
      repo = FakeSystemRepository(tenant: detail('t1'));
      c = SystemTenantDetailController(tenantId: 't1', repo: repo);
    });

    tearDown(() => c.dispose());

    test('load, then suspend and activate update the state and report the result', () async {
      await c.load();
      expect(c.tenant!.suspended, isFalse);

      final suspended = await c.suspend();
      expect(suspended, isA<Ok<SystemTenantDetail>>());
      expect(c.tenant!.suspended, isTrue);
      expect(c.busy, isFalse);

      await c.activate();
      expect(c.tenant!.suspended, isFalse);
      expect(repo.statusCalls, ['suspend', 'activate']);
    });

    test('a failed suspend keeps the tenant as it was and returns the error', () async {
      await c.load();
      repo.statusError = appError('Эрх байхгүй', kind: ErrorKind.forbidden, status: 403);
      final result = await c.suspend();
      expect(result, isA<Err<SystemTenantDetail>>());
      expect(c.tenant!.suspended, isFalse);
      expect(c.busy, isFalse);
    });

    test('only one action at a time: a second tap while busy is ignored', () async {
      await c.load();
      final hold = Completer<void>();
      repo.holdSuspend = hold;
      final first = c.suspend();
      expect(c.busy, isTrue);
      final second = await c.suspend();
      expect(second, isA<Err<SystemTenantDetail>>());
      expect((await c.sendActivationCode()), isA<Err<SystemActivationSent>>());
      hold.complete();
      await first;
      expect(repo.statusCalls, ['suspend'], reason: 'the server saw one request');
    });

    test('activation code: success carries the masked phone, failures the server code', () async {
      await c.load();
      final ok = await c.sendActivationCode();
      expect((ok as Ok<SystemActivationSent>).value.maskedPhone, '99***33');
      expect(repo.codeSent, ['t1']);

      repo.codeError = appError('Хэт олон хүсэлт', status: 429, code: SystemErrorCodes.throttled);
      final throttled = await c.sendActivationCode();
      expect((throttled as Err<SystemActivationSent>).error.code, SystemErrorCodes.throttled);
      expect(c.busy, isFalse);
    });

    test('a failed first load is an error; adopt() replaces the data', () async {
      repo.getError = appError('Олдсонгүй', kind: ErrorKind.notFound, status: 404);
      await c.load();
      expect(c.state, isA<AsyncError<SystemTenantDetail>>());
      c.adopt(detail('t1', name: 'Засагдсан'));
      expect(c.tenant!.name, 'Засагдсан');
    });
  });

  group('SystemTenantFormController — create', () {
    late FakeSystemRepository repo;
    late SystemTenantFormController c;

    setUp(() {
      repo = FakeSystemRepository();
      c = SystemTenantFormController(
        repo: repo,
        lookupDebounce: Duration.zero,
        addressDebounce: Duration.zero,
      );
    });

    tearDown(() => c.dispose());

    void fillValid({String regno = '1234567'}) {
      c.regnoCtrl.text = regno;
      c.nameCtrl.text = 'Төв Авто ХХК';
      c.ownerNameCtrl.text = 'Дорж Бат';
      c.phoneCtrl.text = '+976 9911-2233';
      c.setLocation(47.9185001, 106.9177002);
    }

    test('empty form: every required field is flagged and nothing is sent', () async {
      expect(await c.submitCreate(), isNull);
      expect(c.fieldErrors.keys, containsAll([
        SystemFormField.name,
        SystemFormField.registerNumber,
        SystemFormField.phone,
        SystemFormField.ownerName,
        SystemFormField.location,
      ]));
      expect(repo.registered, isEmpty);
    });

    test('a valid org form sends the normalised draft — and NO password', () async {
      fillValid();
      c.emailCtrl.text = ' shop@x.mn ';
      final result = await c.submitCreate();
      expect(result, isNotNull);
      final draft = repo.registered.single;
      expect(draft.registerNumber, '1234567');
      expect(draft.phone, '99112233', reason: '+976 and the dash are stripped');
      expect(draft.ownerName, 'Дорж Бат');
      expect(draft.latitude, 47.9185, reason: 'rounded to 6 decimals');
      final json = draft.toJson();
      expect(json.containsKey('password'), isFalse);
      expect(json['email'], 'shop@x.mn');
      expect(json.containsKey('khoroo'), isFalse, reason: 'blank optional fields are not sent');
    });

    test('a person regno needs no owner name; the field is hidden and not sent', () async {
      c.regnoCtrl.text = 'ҮҮ99993333';
      expect(c.isPerson, isTrue);
      expect(c.needsOwnerName, isFalse);
      c.nameCtrl.text = 'Бат Дорж';
      c.phoneCtrl.text = '99112233';
      c.setLocation(47.9, 106.9);
      c.ownerNameCtrl.text = 'ignored';
      await c.submitCreate();
      expect(repo.registered.single.ownerName, isNull);
    });

    test('bad regno / phone / email are rejected client-side', () async {
      fillValid(regno: '12');
      c.phoneCtrl.text = '123';
      c.emailCtrl.text = 'not-an-email';
      await c.submitCreate();
      expect(c.fieldErrors.keys, containsAll([SystemFormField.registerNumber, SystemFormField.phone, SystemFormField.email]));
      expect(repo.registered, isEmpty);
    });

    test('server 409/422 field errors land on the form fields (signup keys mapped)', () async {
      fillValid();
      repo.registerError = appError(
        'Энэ регистр бүртгэлтэй.',
        status: 409,
        code: SystemErrorCodes.conflict,
        fields: {'registerNumber': 'Энэ регистр бүртгэлтэй.', 'adminPhone': 'Утас бүртгэлтэй.', 'orgEmail': 'Имэйл бүртгэлтэй.', 'latitude': 'Байршил'},
      );
      expect(await c.submitCreate(), isNull);
      expect(c.error(SystemFormField.registerNumber), 'Энэ регистр бүртгэлтэй.');
      expect(c.error(SystemFormField.phone), 'Утас бүртгэлтэй.');
      expect(c.error(SystemFormField.email), 'Имэйл бүртгэлтэй.');
      expect(c.error(SystemFormField.location), 'Байршил');
      expect(c.errorText, isNull, reason: 'field errors are shown on the fields, not as a banner');
      expect(c.saving, isFalse);
    });

    test('an error without fields becomes the banner text', () async {
      fillValid();
      repo.registerError = appError('Серверийн алдаа гарлаа', kind: ErrorKind.server, status: 500);
      await c.submitCreate();
      expect(c.errorText, isNotNull);
    });

    test('editing a field clears just its error', () async {
      await c.submitCreate();
      expect(c.error(SystemFormField.name), isNotNull);
      c.onNameChanged();
      expect(c.error(SystemFormField.name), isNull);
      expect(c.error(SystemFormField.phone), isNotNull);
    });

    test('a valid regno looks up the registered name and fills it — unless the name was typed', () async {
      repo.lookupName = 'Бүртгэлтэй ХХК';
      c.regnoCtrl.text = '1234567';
      c.onRegnoChanged();
      await pumpEventQueue();
      expect(repo.lookups, ['1234567']);
      expect(c.nameCtrl.text, 'Бүртгэлтэй ХХК');
      expect(c.lookupFound, isTrue);

      // Same number again: no second request.
      c.onRegnoChanged();
      await pumpEventQueue();
      expect(repo.lookups, hasLength(1));

      // A typed name is never overwritten by a later lookup.
      c.nameCtrl.text = 'Миний нэр';
      c.onNameChanged();
      repo.lookupName = 'Өөр нэр';
      c.regnoCtrl.text = '7654321';
      c.onRegnoChanged();
      await pumpEventQueue();
      expect(c.nameCtrl.text, 'Миний нэр');
    });

    test('an invalid regno does not look anything up; a failed lookup can be retried', () async {
      c.regnoCtrl.text = '123';
      c.onRegnoChanged();
      await pumpEventQueue();
      expect(repo.lookups, isEmpty);

      repo.lookupFails = true;
      c.regnoCtrl.text = '1234567';
      c.onRegnoChanged();
      await pumpEventQueue();
      expect(c.lookingUp, isFalse);
      repo.lookupFails = false;
      repo.lookupName = 'Дахин';
      c.onRegnoChanged();
      await pumpEventQueue();
      expect(c.nameCtrl.text, 'Дахин');
    });

    test('the pin fills the address once; hand-edited address fields are never overwritten', () async {
      c.setLocation(47.9, 106.9);
      await pumpEventQueue();
      expect(c.cityCtrl.text, 'Улаанбаатар');
      expect(c.addressCtrl.text, 'Зайсан');

      c.addressCtrl.text = 'Миний хаяг';
      c.onAddressEdited(SystemFormField.address);
      c.setLocation(47.91, 106.91);
      await pumpEventQueue();
      expect(c.addressCtrl.text, 'Миний хаяг');
      expect(c.resolvingAddress, isFalse);
    });

    test('a stale address answer for an old pin is dropped', () async {
      c.setLocation(47.9, 106.9);
      c.setLocation(48.0, 107.0); // moved before the first answer
      await pumpEventQueue();
      expect(c.latitude, 48.0);
      expect(c.resolvingAddress, isFalse);
    });

    test('mapServerFieldErrors: person admin errors go to the name field', () {
      final m = SystemTenantFormController.mapServerFieldErrors(
        {'firstName': 'a', 'adminPhone': 'b', 'weird': 'c'},
        isPerson: true,
      );
      expect(m[SystemFormField.name], 'a');
      expect(m[SystemFormField.phone], 'b');
      expect(m['_'], 'c');
      final org = SystemTenantFormController.mapServerFieldErrors({'firstName': 'x'}, isPerson: false);
      expect(org[SystemFormField.ownerName], 'x');
    });
  });

  group('SystemTenantFormController — edit', () {
    late FakeSystemRepository repo;
    late SystemTenantDetail existing;
    late SystemTenantFormController c;

    setUp(() {
      repo = FakeSystemRepository();
      existing = detail('t1');
      c = SystemTenantFormController(repo: repo, existing: existing, addressDebounce: Duration.zero);
    });

    tearDown(() => c.dispose());

    test('starts from the current data and has no changes', () {
      expect(c.isEdit, isTrue);
      expect(c.nameCtrl.text, 'Төв Авто');
      expect(c.phone2Ctrl.text, '88112233');
      expect(c.hasLocation, isTrue);
      expect(c.buildPatch(), isEmpty);
      expect(c.hasChanges, isFalse);
      expect(c.needsOwnerName, isFalse, reason: 'the owner is not editable here');
    });

    test('an untouched save sends nothing and reports "no change"', () async {
      final result = await c.submitEdit();
      expect(result!.changed, isFalse);
      expect(repo.patches, isEmpty);
    });

    test('the PATCH holds only what changed', () async {
      c.nameCtrl.text = 'Шинэ нэр';
      c.phone2Ctrl.text = '';
      c.setAcceptsOnlineBooking(true);
      c.cityCtrl.text = 'Дархан';
      c.branchPhoneCtrl.text = '7011 9999';
      await c.submitEdit();
      expect(repo.patches.single, {
        'name': 'Шинэ нэр',
        'phone2': '',
        'acceptsOnlineBooking': true,
        'branch': {'phone': '70119999', 'city': 'Дархан'},
      });
    });

    test('email can be cleared with an empty string', () {
      c.emailCtrl.text = '';
      expect(c.buildPatch(), {'email': ''});
    });

    test('latitude and longitude always travel together', () {
      c.setLocation(48.5, existing.primaryBranch!.longitude!);
      final branch = c.buildPatch()['branch'] as Map<String, Object?>;
      expect(branch, {'latitude': 48.5, 'longitude': 106.9});
    });

    test('formatting differences alone are not a change (phone with spaces / +976)', () {
      c.phoneCtrl.text = '+976 9911 2233';
      expect(c.buildPatch(), isEmpty);
    });

    test('an invalid phone2 / branch phone blocks the save', () async {
      c.phone2Ctrl.text = '12';
      c.branchPhoneCtrl.text = '34';
      expect(await c.submitEdit(), isNull);
      expect(c.fieldErrors.keys, containsAll([SystemFormField.phone2, SystemFormField.branchPhone]));
      expect(repo.patches, isEmpty);
    });

    test('PLAN 403 is shown as a banner (the toggle belongs to no single field)', () async {
      c.setAcceptsOnlineBooking(true);
      repo.updateError = appError(
        'Энэ байгууллагын багц онлайн цаг захиалгыг дэмжихгүй байна.',
        status: 403,
        code: SystemErrorCodes.plan,
        kind: ErrorKind.forbidden,
      );
      expect(await c.submitEdit(), isNull);
      expect(c.errorText, contains('багц'));
    });

    test('409 conflicts bind to the fields', () async {
      c.emailCtrl.text = 'taken@x.mn';
      repo.updateError = appError(
        'Энэ имэйл өөр байгууллагад ашиглагдсан байна.',
        status: 409,
        code: SystemErrorCodes.conflict,
        fields: {'email': 'Энэ имэйл өөр байгууллагад ашиглагдсан байна.'},
      );
      await c.submitEdit();
      expect(c.error(SystemFormField.email), isNotNull);
    });

    test('regno edits never trigger an eBarimt lookup in edit mode', () async {
      c.regnoCtrl.text = '7654321';
      c.onRegnoChanged();
      await pumpEventQueue();
      expect(repo.lookups, isEmpty);
    });
  });

  group('SystemPasswordController', () {
    late FakeSystemRepository repo;
    late SystemPasswordController c;

    setUp(() {
      repo = FakeSystemRepository();
      c = SystemPasswordController(repo: repo);
    });

    tearDown(() => c.dispose());

    test('client-side checks: current required, 8+ chars, different, confirmation matches', () async {
      expect(await c.submit(), isFalse);
      expect(c.fieldErrors.keys, containsAll(['currentPassword', 'newPassword']));

      c.currentCtrl.text = 'oldpassword';
      c.newCtrl.text = 'short';
      c.confirmCtrl.text = 'short';
      expect(await c.submit(), isFalse);
      expect(c.error('newPassword'), contains('8'));

      c.newCtrl.text = 'oldpassword';
      c.confirmCtrl.text = 'oldpassword';
      expect(await c.submit(), isFalse);
      expect(c.error('newPassword'), contains('өөр'));

      c.newCtrl.text = 'brand-new-pass';
      c.confirmCtrl.text = 'different';
      expect(await c.submit(), isFalse);
      expect(c.error('confirmPassword'), isNotNull);
      expect(repo.passwordChanges, isEmpty);
    });

    test('a valid change goes to the server and succeeds', () async {
      c.currentCtrl.text = 'oldpassword';
      c.newCtrl.text = 'brand-new-pass';
      c.confirmCtrl.text = 'brand-new-pass';
      expect(await c.submit(), isTrue);
      expect(repo.passwordChanges.single, (current: 'oldpassword', next: 'brand-new-pass'));
      expect(c.saving, isFalse);
    });

    test('a wrong current password (422 PASSWORD_INVALID) is shown on that field', () async {
      c.currentCtrl.text = 'wrong-old';
      c.newCtrl.text = 'brand-new-pass';
      c.confirmCtrl.text = 'brand-new-pass';
      repo.passwordError = appError(
        'Одоогийн нууц үг буруу байна.',
        status: 422,
        code: 'PASSWORD_INVALID',
        fields: {'currentPassword': 'Буруу байна.'},
      );
      expect(await c.submit(), isFalse);
      expect(c.error('currentPassword'), 'Буруу байна.');
      expect(c.errorText, isNull);
    });

    test('a throttled / network failure is a banner', () async {
      c.currentCtrl.text = 'oldpassword';
      c.newCtrl.text = 'brand-new-pass';
      c.confirmCtrl.text = 'brand-new-pass';
      repo.passwordError = appError('Хэт олон оролдлого', status: 429);
      expect(await c.submit(), isFalse);
      expect(c.errorText, isNotNull);
    });
  });
}
