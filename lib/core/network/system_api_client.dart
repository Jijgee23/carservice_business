import 'dart:async';

import 'package:carservice_business/core/domain/system_session.dart';
import 'package:carservice_business/core/network/api_client.dart';
import 'package:carservice_business/core/network/token_interceptor.dart' show RefreshOutcome;
import 'package:carservice_business/core/services/system_session_store.dart';
import 'package:dio/dio.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

/// HTTP client for the system realm (`/api/v1/system/*`): the same base URL
/// as [ApiService] but its own Dio, so a system token never rides on a tenant
/// call (or the reverse) and the tenant client's branch / device interceptors
/// stay out of it.
class SystemApiService {
  static final SystemApiService instance = SystemApiService._internal();
  factory SystemApiService() => instance;

  late final Dio _dio;

  SystemApiService._internal() {
    _dio = Dio(
      BaseOptions(
        responseType: ResponseType.json,
        baseUrl: dotenv.env['BASE_URL']!,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 30),
        sendTimeout: const Duration(seconds: 30),
        headers: {'Content-Type': 'application/json; charset=UTF-8'},
      ),
    );
    _dio.interceptors.add(const TransferTimeoutInterceptor());
    _dio.interceptors.add(SystemTokenInterceptor(_dio));
  }

  Dio get dio => _dio;
}

/// Adds the system bearer token and, on a 401, refreshes once (single-flight)
/// and replays the request — the system-realm twin of `TokenInterceptor`, with
/// the same rules:
///
/// - the session ends only when `system/auth/refresh` itself rejects the
///   refresh token (401/403: invalid, expired, reused, or the admin was
///   deactivated); a network blip, a 429 or a 5xx never signs anyone out;
/// - an error from the *replayed* request is passed to the caller as-is;
/// - the replay keeps every request option and re-sends a fresh multipart
///   body; a replay that 401s again is not refreshed a second time.
class SystemTokenInterceptor extends Interceptor {
  SystemTokenInterceptor(this.dio, {Dio? refreshDio})
    : _refreshDio =
          refreshDio ??
          Dio(
            BaseOptions(
              baseUrl: dio.options.baseUrl,
              headers: {'Content-Type': 'application/json'},
              connectTimeout: const Duration(seconds: 30),
              receiveTimeout: const Duration(seconds: 30),
            ),
          );

  final Dio dio;
  final Dio _refreshDio;

  static const refreshPath = 'system/auth/refresh';
  static const _retriedKey = 'system_token_interceptor_retried';

  Future<RefreshOutcome>? _inFlight;

  @override
  Future<void> onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    final session = SystemSessionStore.session;
    if (session != null) {
      options.headers['Authorization'] = 'Bearer ${session.accessToken}';
    }
    handler.next(options);
  }

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final req = err.requestOptions;
    if (err.response?.statusCode != 401 ||
        req.path == refreshPath ||
        req.extra[_retriedKey] == true ||
        SystemSessionStore.session == null) {
      return handler.next(err);
    }

    final outcome = await (_inFlight ??= _refresh().whenComplete(() => _inFlight = null));

    switch (outcome) {
      case RefreshOutcome.rejected:
        await _forceLogout();
        return handler.next(err);
      case RefreshOutcome.transient:
        return handler.next(err);
      case RefreshOutcome.refreshed:
        try {
          return handler.resolve(await dio.fetch<dynamic>(_replayOf(req)));
        } on DioException catch (retryError) {
          return handler.next(retryError);
        }
    }
  }

  RequestOptions _replayOf(RequestOptions req) {
    final data = req.data;
    return req.copyWith(
      data: data is FormData ? data.clone() : data,
      headers: {...req.headers, 'Authorization': 'Bearer ${SystemSessionStore.session?.accessToken}'},
      extra: {...req.extra, _retriedKey: true},
    );
  }

  Future<RefreshOutcome> _refresh() async {
    final session = SystemSessionStore.session;
    if (session == null) return RefreshOutcome.rejected;

    final Response<dynamic> res;
    try {
      res = await _refreshDio.post<dynamic>(
        refreshPath,
        data: {'refreshToken': session.refreshToken},
        options: Options(validateStatus: (_) => true),
      );
    } on DioException {
      return RefreshOutcome.transient;
    }

    final status = res.statusCode ?? 0;
    final data = res.data;
    if (status == 200 && data is Map) {
      // Re-read after the await: a password change that landed meanwhile
      // already stored a newer pair and must not be overwritten.
      final latest = SystemSessionStore.session;
      if (latest == null) return RefreshOutcome.rejected;
      final next = SystemSession.fromAuthReply(data, previous: latest);
      if (next != null) {
        SystemSessionStore.session = next;
        return RefreshOutcome.refreshed;
      }
    }
    if (status == 401 || status == 403) return RefreshOutcome.rejected;
    return RefreshOutcome.transient;
  }

  Future<void> _forceLogout() async {
    await SystemSessionStore.clear();
    SystemSessionStore.onUnauthorized?.call();
  }
}
