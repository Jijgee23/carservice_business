import 'dart:convert';
import 'dart:typed_data';

import 'package:carservice_business/core/domain/system_session.dart';
import 'package:carservice_business/core/network/system_api_client.dart';
import 'package:carservice_business/core/services/system_session_store.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/hive_test_setup.dart';

/// Answers each request from a per-path script and records what was sent.
class _ScriptedAdapter implements HttpClientAdapter {
  _ScriptedAdapter(this.script);

  final Map<String, List<(int, Object?)>> script;
  final requests = <RequestOptions>[];
  final sentBodies = <String>[];
  final failPaths = <String>{};

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (requestStream != null) {
      final bytes = <int>[];
      await for (final chunk in requestStream) {
        bytes.addAll(chunk);
      }
      sentBodies.add(utf8.decode(bytes, allowMalformed: true));
    }
    if (failPaths.contains(options.path)) {
      throw DioException.connectionError(requestOptions: options, reason: 'offline');
    }
    final queue = script[options.path];
    if (queue == null || queue.isEmpty) {
      throw StateError('No scripted reply for ${options.path}');
    }
    final (status, body) = queue.removeAt(0);
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}

  List<String> get paths => requests.map((r) => r.path).toList();

  String? authOf(int i) => requests[i].headers['Authorization'] as String?;
}

SystemSession _session({String access = 'access-1', String refresh = 'refresh-1'}) => SystemSession(
  accessToken: access,
  refreshToken: refresh,
  admin: const SystemAdmin(
    id: 'a-1',
    email: 'staff@x.mn',
    firstName: 'Бат',
    lastName: 'Болд',
    kind: 'STAFF',
    permissions: ['tenants.view'],
  ),
);

void main() {
  setUpAll(openTestHiveBoxes);

  late _ScriptedAdapter adapter;
  late Dio dio;
  late int forcedLogouts;

  // The refresh reply carries tokens only — the admin stays the stored one.
  const refreshed = {'accessToken': 'access-2', 'refreshToken': 'refresh-2'};

  setUp(() {
    SystemSessionStore.session = _session();
    forcedLogouts = 0;
    SystemSessionStore.onUnauthorized = () => forcedLogouts++;
    adapter = _ScriptedAdapter({});
    dio = Dio(BaseOptions(baseUrl: 'https://api.test/'))..httpClientAdapter = adapter;
    final refreshDio = Dio(BaseOptions(baseUrl: 'https://api.test/'))..httpClientAdapter = adapter;
    dio.interceptors.add(SystemTokenInterceptor(dio, refreshDio: refreshDio));
  });

  tearDown(() async {
    SystemSessionStore.onUnauthorized = null;
    await SystemSessionStore.clear();
  });

  test('sends the system bearer token', () async {
    adapter.script['system/me'] = [(200, {'ok': true})];
    await dio.get<dynamic>('system/me');
    expect(adapter.authOf(0), 'Bearer access-1');
  });

  test('401 → refresh → replay with the new token; the pair is rotated and the admin kept', () async {
    adapter.script
      ..['system/tenants'] = [
        (401, {'error': 'expired'}),
        (200, {'ok': true}),
      ]
      ..['system/auth/refresh'] = [(200, refreshed)];

    final res = await dio.get<dynamic>('system/tenants');

    expect(res.statusCode, 200);
    expect(adapter.paths, ['system/tenants', 'system/auth/refresh', 'system/tenants']);
    expect(jsonDecode(adapter.sentBodies.single), {'refreshToken': 'refresh-1'});
    expect(adapter.authOf(2), 'Bearer access-2');
    final stored = SystemSessionStore.session!;
    expect(stored.accessToken, 'access-2');
    expect(stored.refreshToken, 'refresh-2');
    expect(stored.admin.email, 'staff@x.mn');
    expect(forcedLogouts, 0);
  });

  test('parallel 401s share ONE refresh (rotation would revoke the second)', () async {
    adapter.script
      ..['system/a'] = [
        (401, {}),
        (200, {'ok': true}),
      ]
      ..['system/b'] = [
        (401, {}),
        (200, {'ok': true}),
      ]
      ..['system/auth/refresh'] = [(200, refreshed)];

    final results = await Future.wait([dio.get<dynamic>('system/a'), dio.get<dynamic>('system/b')]);

    expect(results.map((r) => r.statusCode), [200, 200]);
    expect(adapter.paths.where((p) => p == 'system/auth/refresh'), hasLength(1));
  });

  test('refresh rejected (401/403) ends the session and signs out once', () async {
    for (final status in [401, 403]) {
      SystemSessionStore.session = _session();
      forcedLogouts = 0;
      adapter.script
        ..['system/tenants'] = [(401, {})]
        ..['system/auth/refresh'] = [(status, {'error': 'reused'})];

      await expectLater(
        dio.get<dynamic>('system/tenants'),
        throwsA(isA<DioException>().having((e) => e.response?.statusCode, 'status', 401)),
      );
      expect(SystemSessionStore.session, isNull, reason: 'refresh $status');
      expect(forcedLogouts, 1, reason: 'refresh $status');
    }
  });

  test('a network blip, a 429 or a 5xx on refresh never signs out', () async {
    for (final scripted in [(429, <String, Object>{}), (500, <String, Object>{})]) {
      adapter.script
        ..['system/tenants'] = [(401, {})]
        ..['system/auth/refresh'] = [scripted];
      await expectLater(dio.get<dynamic>('system/tenants'), throwsA(isA<DioException>()));
      expect(SystemSessionStore.session, isNotNull, reason: 'refresh ${scripted.$1}');
    }
    adapter
      ..failPaths.add('system/auth/refresh')
      ..script['system/tenants'] = [(401, {})];
    await expectLater(dio.get<dynamic>('system/tenants'), throwsA(isA<DioException>()));
    expect(SystemSessionStore.session, isNotNull);
    expect(forcedLogouts, 0);
    expect(SystemSessionStore.session!.refreshToken, 'refresh-1', reason: 'unchanged on a transient failure');
  });

  test('an error from the replayed request is the caller\'s, not a sign-out', () async {
    adapter.script
      ..['system/tenants/x'] = [
        (401, {}),
        (404, {'error': 'Байгууллага олдсонгүй.'}),
      ]
      ..['system/auth/refresh'] = [(200, refreshed)];

    await expectLater(
      dio.get<dynamic>('system/tenants/x'),
      throwsA(isA<DioException>().having((e) => e.response?.statusCode, 'status', 404)),
    );
    expect(SystemSessionStore.session!.accessToken, 'access-2');
    expect(forcedLogouts, 0);
  });

  test('a replay that 401s again is not refreshed a second time', () async {
    adapter.script
      ..['system/tenants'] = [(401, {}), (401, {})]
      ..['system/auth/refresh'] = [(200, refreshed)];

    await expectLater(dio.get<dynamic>('system/tenants'), throwsA(isA<DioException>()));
    expect(adapter.paths.where((p) => p == 'system/auth/refresh'), hasLength(1));
  });

  test('without a session a 401 is passed through untouched', () async {
    await SystemSessionStore.clear();
    adapter.script['system/me'] = [(401, {})];
    await expectLater(dio.get<dynamic>('system/me'), throwsA(isA<DioException>()));
    expect(adapter.paths, ['system/me']);
    expect(forcedLogouts, 0);
  });

  test('non-401 errors are not refreshed', () async {
    adapter.script['system/tenants'] = [(403, {'error': 'Эрх байхгүй'})];
    await expectLater(dio.get<dynamic>('system/tenants'), throwsA(isA<DioException>()));
    expect(adapter.paths, ['system/tenants']);
  });

  test('a corrupt stored session reads as signed out', () async {
    expect(SystemSession.tryParse({'accessToken': 'a'}), isNull);
    expect(SystemSession.tryParse('nope'), isNull);
    expect(SystemSession.tryParse({'accessToken': 'a', 'refreshToken': 'r', 'admin': {'id': ''}}), isNull);
  });
}
