import 'dart:convert';
import 'dart:typed_data';

import 'package:carservice_business/core/domain/system_session.dart';
import 'package:carservice_business/core/errors/app_error.dart';
import 'package:carservice_business/core/services/system_session_store.dart';
import 'package:carservice_business/core/utils/result.dart';
import 'package:carservice_business/features/system/data/system_repository.dart';
import 'package:carservice_business/features/system/domain/system_models.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/hive_test_setup.dart';

/// Replies per "METHOD path" and records the request (query + decoded body).
class _Adapter implements HttpClientAdapter {
  final script = <String, List<(int, Object?)>>{};
  final requests = <({String method, String path, Map<String, dynamic> query, Object? body})>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    Object? body;
    if (requestStream != null) {
      final bytes = <int>[];
      await for (final chunk in requestStream) {
        bytes.addAll(chunk);
      }
      if (bytes.isNotEmpty) body = jsonDecode(utf8.decode(bytes));
    }
    requests.add((method: options.method, path: options.path, query: options.queryParameters, body: body));
    final key = '${options.method} ${options.path}';
    final queue = script[key];
    if (queue == null || queue.isEmpty) throw StateError('No scripted reply for $key');
    final (status, data) = queue.removeAt(0);
    return ResponseBody.fromString(
      jsonEncode(data),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

const _tenantJson = {
  'id': 't1',
  'slug': 'tuv-avto',
  'name': 'Төв Авто',
  'registerNumber': '1234567',
  'email': 'shop@x.mn',
  'phone1': '99112233',
  'phone2': null,
  'logoUrl': null,
  'plan': 'FREE',
  'suspended': false,
  'isTest': false,
  'acceptsOnlineBooking': true,
  'createdAt': '2026-11-18T10:00:00.000Z',
  'owners': [
    {'id': 'o1', 'firstName': 'Дорж', 'lastName': 'Бат', 'phone': '99112233', 'email': null, 'activated': false},
  ],
  'primaryBranch': {
    'id': 'b1',
    'name': 'Үндсэн салбар',
    'phone': null,
    'city': 'Улаанбаатар',
    'district': null,
    'khoroo': null,
    'address': 'Өнөр 12',
    'latitude': 47.9,
    'longitude': 106.9,
  },
  'branchCount': 1,
  'employeeCount': 3,
};

void main() {
  setUpAll(openTestHiveBoxes);

  late _Adapter adapter;
  late RemoteSystemRepository repo;

  setUp(() {
    adapter = _Adapter();
    repo = RemoteSystemRepository(dio: Dio(BaseOptions(baseUrl: 'https://api.test/'))..httpClientAdapter = adapter);
  });

  tearDown(SystemSessionStore.clear);

  test('me() parses the admin and permissions', () async {
    adapter.script['GET system/me'] = [
      (200, {
        'admin': {
          'id': 'a1',
          'email': 'r@x.mn',
          'firstName': 'Р',
          'lastName': 'Т',
          'kind': 'ROOT',
          'permissions': ['tenants.view', 'tenants.edit'],
        },
      }),
    ];
    final admin = (await repo.me() as Ok<SystemAdmin>).value;
    expect(admin.isRoot, isTrue);
    expect(admin.can('tenants.edit'), isTrue);
    expect(admin.can('tenants.create'), isFalse, reason: 'fail-closed: only listed codes');
  });

  test('listTenants: page, size, trimmed query and status go in the query string', () async {
    adapter.script['GET system/tenants'] = [
      (200, {
        'tenants': [
          {
            'id': 't1',
            'name': 'Төв Авто',
            'registerNumber': '1234567',
            'phone1': '99112233',
            'email': null,
            'plan': 'FREE',
            'suspended': true,
            'isTest': false,
            'createdAt': '2026-11-18T10:00:00.000Z',
            'owner': {'id': 'o1', 'firstName': 'Д', 'lastName': 'Б', 'phone': '99112233', 'email': null, 'activated': false},
          },
        ],
        'pagination': {'page': 2, 'pageSize': 20, 'total': 41, 'totalPages': 3, 'hasPrev': true, 'hasNext': true},
      }),
    ];
    final page = (await repo.listTenants(query: '  авто ', status: SystemTenantStatus.suspended, page: 2) as Ok<SystemTenantPage>).value;
    expect(adapter.requests.single.query, {'page': 2, 'pageSize': 20, 'q': 'авто', 'status': 'suspended'});
    expect(page.page, 2);
    expect(page.hasNext, isTrue);
    expect(page.total, 41);
    expect(page.items.single.suspended, isTrue);
    expect(page.items.single.ownerPending, isTrue);
  });

  test('listTenants without a query / status sends neither', () async {
    adapter.script['GET system/tenants'] = [
      (200, {'tenants': [], 'pagination': {'page': 1, 'total': 0, 'hasNext': false}}),
    ];
    await repo.listTenants(query: '  ');
    expect(adapter.requests.single.query.containsKey('q'), isFalse);
    expect(adapter.requests.single.query.containsKey('status'), isFalse);
  });

  test('a malformed list reply is a clean error, not a crash', () async {
    adapter.script['GET system/tenants'] = [(200, {'unexpected': true})];
    final result = await repo.listTenants();
    expect(result, isA<Err<SystemTenantPage>>());
  });

  test('getTenant parses every section; the id is path-encoded', () async {
    adapter.script['GET system/tenants/a%2Fb'] = [
      (200, {'tenant': _tenantJson}),
    ];
    final t = (await repo.getTenant('a/b') as Ok<SystemTenantDetail>).value;
    expect(t.name, 'Төв Авто');
    expect(t.owner!.activated, isFalse);
    expect(t.ownerPending, isTrue);
    expect(t.primaryBranch!.addressLine, 'Улаанбаатар, Өнөр 12');
    expect(t.primaryBranch!.hasLocation, isTrue);
    expect(t.branchCount, 1);
    expect(t.employeeCount, 3);
    expect(t.acceptsOnlineBooking, isTrue);
    expect(t.phone2, isNull);
  });

  test('a 404 maps to notFound with the server text', () async {
    adapter.script['GET system/tenants/x'] = [
      (404, {'error': 'Байгууллага олдсонгүй.', 'code': 'NOT_FOUND'}),
    ];
    final err = (await repo.getTenant('x') as Err<SystemTenantDetail>).error;
    expect(err.kind, ErrorKind.notFound);
    expect(err.code, 'NOT_FOUND');
  });

  test('registerTenant posts the draft (no password) and reads the activation info', () async {
    adapter.script['POST system/tenants'] = [
      (201, {
        'tenant': _tenantJson,
        'activation': {'ownerId': 'o1', 'phone': '99112233', 'activated': false},
      }),
    ];
    const draft = SystemTenantDraft(
      orgName: 'Төв Авто',
      registerNumber: '1234567',
      phone: '99112233',
      ownerName: 'Дорж Бат',
      latitude: 47.9,
      longitude: 106.9,
    );
    final result = (await repo.registerTenant(draft) as Ok<SystemTenantRegistered>).value;
    expect(adapter.requests.single.body, {
      'orgName': 'Төв Авто',
      'registerNumber': '1234567',
      'phone': '99112233',
      'ownerName': 'Дорж Бат',
      'latitude': 47.9,
      'longitude': 106.9,
    });
    expect(result.ownerId, 'o1');
    expect(result.tenant.id, 't1');
  });

  test('a 409 conflict keeps code + fieldErrors', () async {
    adapter.script['POST system/tenants'] = [
      (409, {
        'error': 'Энэ регистр бүртгэлтэй.',
        'code': 'CONFLICT',
        'fieldErrors': {'registerNumber': 'Энэ регистр бүртгэлтэй.'},
      }),
    ];
    final err = (await repo.registerTenant(
      const SystemTenantDraft(orgName: 'a', registerNumber: '1', phone: '1', latitude: 1, longitude: 1),
    ) as Err<SystemTenantRegistered>).error;
    expect(err.statusCode, 409);
    expect(err.code, SystemErrorCodes.conflict);
    expect(err.fieldErrors, {'registerNumber': 'Энэ регистр бүртгэлтэй.'});
  });

  test('updateTenant PATCHes exactly the given fields and reads `changed`', () async {
    adapter.script['PATCH system/tenants/t1'] = [
      (200, {'tenant': _tenantJson, 'changed': false}),
    ];
    final updated = (await repo.updateTenant('t1', {
      'name': 'Шинэ',
      'branch': {'city': 'Дархан'},
    }) as Ok<SystemTenantUpdated>).value;
    expect(adapter.requests.single.body, {
      'name': 'Шинэ',
      'branch': {'city': 'Дархан'},
    });
    expect(updated.changed, isFalse);
  });

  test('suspend / activate are bodyless POSTs that return the tenant', () async {
    adapter.script['POST system/tenants/t1/suspend'] = [
      (200, {'tenant': {..._tenantJson, 'suspended': true}}),
    ];
    adapter.script['POST system/tenants/t1/activate'] = [
      (200, {'tenant': _tenantJson}),
    ];
    expect(((await repo.suspendTenant('t1')) as Ok<SystemTenantDetail>).value.suspended, isTrue);
    expect(((await repo.activateTenant('t1')) as Ok<SystemTenantDetail>).value.suspended, isFalse);
    expect(adapter.requests.map((r) => r.body), [null, null]);
  });

  test('sendActivationCode returns the masked phone; codes survive the mapping', () async {
    adapter.script['POST system/tenants/t1/owner/activation-code'] = [
      (200, {'sent': true, 'ownerId': 'o1', 'maskedPhone': '99***33'}),
      (409, {'error': 'Эзэн аль хэдийн идэвхжсэн.', 'code': 'ALREADY_ACTIVE'}),
      (429, {'error': 'Түр хүлээнэ үү.', 'code': 'THROTTLED'}),
      (502, {'error': 'SMS илгээж чадсангүй.', 'code': 'SMS_FAILED'}),
    ];
    expect(((await repo.sendActivationCode('t1')) as Ok<SystemActivationSent>).value.maskedPhone, '99***33');
    expect(((await repo.sendActivationCode('t1')) as Err<SystemActivationSent>).error.code, SystemErrorCodes.alreadyActive);
    expect(((await repo.sendActivationCode('t1')) as Err<SystemActivationSent>).error.code, SystemErrorCodes.throttled);
    expect(((await repo.sendActivationCode('t1')) as Err<SystemActivationSent>).error.code, SystemErrorCodes.smsFailed);
  });

  test('changePassword stores the NEW token pair the server hands back (admin kept)', () async {
    SystemSessionStore.session = const SystemSession(
      accessToken: 'old-access',
      refreshToken: 'old-refresh',
      admin: SystemAdmin(id: 'a1', email: 's@x.mn', firstName: 'Б', lastName: 'Б', kind: 'STAFF', permissions: ['tenants.view']),
    );
    adapter.script['PUT system/me/password'] = [
      (200, {'ok': true, 'accessToken': 'new-access', 'refreshToken': 'new-refresh', 'accessTokenExpiresInSeconds': 3600}),
    ];
    final result = await repo.changePassword(currentPassword: 'old-password', newPassword: 'new-password-1');
    expect(result, isA<Ok<void>>());
    expect(adapter.requests.single.body, {'currentPassword': 'old-password', 'newPassword': 'new-password-1'});
    final stored = SystemSessionStore.session!;
    expect(stored.accessToken, 'new-access');
    expect(stored.refreshToken, 'new-refresh');
    expect(stored.admin.email, 's@x.mn');
  });

  test('changePassword rejected (422) leaves the stored tokens alone', () async {
    SystemSessionStore.session = const SystemSession(
      accessToken: 'old-access',
      refreshToken: 'old-refresh',
      admin: SystemAdmin(id: 'a1', email: 's@x.mn', firstName: 'Б', lastName: 'Б', kind: 'STAFF', permissions: []),
    );
    adapter.script['PUT system/me/password'] = [
      (422, {'error': 'Одоогийн нууц үг буруу байна.', 'code': 'PASSWORD_INVALID', 'fieldErrors': {'currentPassword': 'Буруу байна.'}}),
    ];
    final err = (await repo.changePassword(currentPassword: 'x', newPassword: 'new-password-1') as Err<void>).error;
    expect(err.fieldErrors, {'currentPassword': 'Буруу байна.'});
    expect(SystemSessionStore.session!.accessToken, 'old-access');
  });

  test('regno lookup: found name, not found, and the public address endpoint', () async {
    adapter.script['GET auth/signup/lookup'] = [
      (200, {'found': true, 'name': 'Бүртгэлтэй ХХК'}),
      (200, {'found': false}),
    ];
    adapter.script['GET auth/signup/address'] = [
      (200, {'city': 'Улаанбаатар', 'district': 'Хан-Уул', 'khoroo': '3-р хороо', 'address': 'Зайсан'}),
    ];
    expect(((await repo.lookupRegisterName('1234567')) as Ok<String?>).value, 'Бүртгэлтэй ХХК');
    expect(adapter.requests.first.query, {'regno': '1234567'});
    expect(((await repo.lookupRegisterName('7654321')) as Ok<String?>).value, isNull);
    final addr = (await repo.addressAt(47.9, 106.9) as Ok<dynamic>).value;
    expect(addr.district, 'Хан-Уул');
    expect(adapter.requests.last.query, {'lat': '47.9', 'lng': '106.9'});
  });
}
