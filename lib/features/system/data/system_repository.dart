import 'package:dio/dio.dart';

import 'package:carservice_business/core/domain/system_session.dart';
import 'package:carservice_business/core/errors/app_error.dart';
import 'package:carservice_business/core/network/dio_error_mapper.dart';
import 'package:carservice_business/core/network/system_api_client.dart';
import 'package:carservice_business/core/services/system_session_store.dart';
import 'package:carservice_business/core/utils/result.dart';
import 'package:carservice_business/features/branches/domain/branch.dart' show BranchPinAddress;
import 'package:carservice_business/features/system/domain/system_models.dart';
import 'package:carservice_business/features/system/domain/system_repository.dart';

/// Remote [SystemRepository] over the system-realm Dio ([SystemApiService]) —
/// bearer token, refresh and replay come from its interceptor.
class RemoteSystemRepository implements SystemRepository {
  RemoteSystemRepository({Dio? dio}) : _dio = dio ?? SystemApiService.instance.dio;

  final Dio _dio;

  Future<Result<T>> _guard<T>(Future<T> Function() run, String fallback) async {
    try {
      return Ok(await run());
    } on DioException catch (e) {
      return Err(mapDioException(e));
    } on AppError catch (e) {
      return Err(e);
    } on FormatException catch (e) {
      return Err(AppError(ErrorKind.unknown, e.message));
    } catch (_) {
      return Err(AppError(ErrorKind.unknown, fallback));
    }
  }

  static Map<dynamic, dynamic> _map(Object? data, String what) {
    if (data is Map) return data;
    throw FormatException('$what буруу байна');
  }

  String _path(String id) => 'system/tenants/${Uri.encodeComponent(id)}';

  static SystemTenantDetail _tenant(Object? data) {
    final tenant = _map(data, 'Харилцагчийн мэдээлэл')['tenant'];
    if (tenant is! Map) throw const FormatException('Харилцагчийн мэдээлэл буруу байна');
    return SystemTenantDetail.fromJson(tenant);
  }

  @override
  Future<Result<SystemAdmin>> me() => _guard(() async {
    final admin = _map((await _dio.get<dynamic>('system/me')).data, 'Профайл')['admin'];
    if (admin is! Map) throw const FormatException('Профайл буруу байна');
    return SystemAdmin.fromJson(admin);
  }, 'Профайл ачаалж чадсангүй');

  @override
  Future<Result<void>> changePassword({required String currentPassword, required String newPassword}) =>
      _guard(() async {
        final res = await _dio.put<dynamic>(
          'system/me/password',
          data: {'currentPassword': currentPassword, 'newPassword': newPassword},
        );
        // Every other device was signed out and this one got a NEW pair: keep
        // it, or the next call 401s and the refresh (old token, revoked) ends
        // the session.
        final data = res.data;
        final next = data is Map ? SystemSession.fromAuthReply(data, previous: SystemSessionStore.session) : null;
        if (next != null) SystemSessionStore.session = next;
      }, 'Нууц үг солиж чадсангүй');

  @override
  Future<Result<SystemTenantPage>> listTenants({
    String? query,
    SystemTenantStatus? status,
    int page = 1,
    int pageSize = 20,
  }) => _guard(() async {
    final q = query?.trim();
    final data = _map(
      (await _dio.get<dynamic>(
        'system/tenants',
        queryParameters: {
          'page': page,
          'pageSize': pageSize,
          if (q != null && q.isNotEmpty) 'q': q,
          'status': ?status?.apiValue,
        },
      )).data,
      'Харилцагчдын жагсаалт',
    );
    final rows = data['tenants'];
    if (rows is! List) throw const FormatException('Харилцагчдын жагсаалт буруу байна');
    final meta = data['pagination'];
    return SystemTenantPage(
      items: [for (final r in rows) if (r is Map) SystemTenantSummary.fromJson(r)],
      page: meta is Map ? (meta['page'] as num?)?.toInt() ?? page : page,
      hasNext: meta is Map && meta['hasNext'] == true,
      total: meta is Map ? (meta['total'] as num?)?.toInt() ?? rows.length : rows.length,
    );
  }, 'Харилцагчдыг ачаалж чадсангүй');

  @override
  Future<Result<SystemTenantDetail>> getTenant(String id) =>
      _guard(() async => _tenant((await _dio.get<dynamic>(_path(id))).data), 'Харилцагчийн мэдээлэл ачаалж чадсангүй');

  @override
  Future<Result<SystemTenantRegistered>> registerTenant(SystemTenantDraft draft) => _guard(() async {
    final data = _map((await _dio.post<dynamic>('system/tenants', data: draft.toJson())).data, 'Бүртгэлийн хариу');
    final activation = data['activation'];
    return SystemTenantRegistered(
      tenant: _tenant(data),
      ownerId: activation is Map ? activation['ownerId']?.toString() ?? '' : '',
      ownerPhone: activation is Map ? activation['phone']?.toString() ?? draft.phone : draft.phone,
    );
  }, 'Харилцагч бүртгэж чадсангүй');

  @override
  Future<Result<SystemTenantUpdated>> updateTenant(String id, Map<String, Object?> patch) => _guard(() async {
    final data = _map((await _dio.patch<dynamic>(_path(id), data: patch)).data, 'Хадгалсан хариу');
    return SystemTenantUpdated(tenant: _tenant(data), changed: data['changed'] == true);
  }, 'Хадгалж чадсангүй');

  @override
  Future<Result<SystemTenantDetail>> suspendTenant(String id) => _guard(
    () async => _tenant((await _dio.post<dynamic>('${_path(id)}/suspend')).data),
    'Түр хааж чадсангүй',
  );

  @override
  Future<Result<SystemTenantDetail>> activateTenant(String id) => _guard(
    () async => _tenant((await _dio.post<dynamic>('${_path(id)}/activate')).data),
    'Дахин нээж чадсангүй',
  );

  @override
  Future<Result<SystemActivationSent>> sendActivationCode(String id) => _guard(() async {
    final data = _map((await _dio.post<dynamic>('${_path(id)}/owner/activation-code')).data, 'Кодын хариу');
    return SystemActivationSent(maskedPhone: data['maskedPhone']?.toString());
  }, 'Код илгээж чадсангүй');

  @override
  Future<Result<String?>> lookupRegisterName(String regno) => _guard(() async {
    final data = _map((await _dio.get<dynamic>('auth/signup/lookup', queryParameters: {'regno': regno})).data, 'Хайлт');
    final name = data['name'];
    return data['found'] == true && name is String && name.isNotEmpty ? name : null;
  }, 'Регистрээр хайж чадсангүй');

  @override
  Future<Result<BranchPinAddress>> addressAt(double lat, double lng) => _guard(
    () async => BranchPinAddress.fromJson(
      (await _dio.get<dynamic>('auth/signup/address', queryParameters: {'lat': '$lat', 'lng': '$lng'})).data,
    ),
    'Хаяг тодорхойлж чадсангүй',
  );
}
