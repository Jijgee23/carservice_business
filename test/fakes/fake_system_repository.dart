import 'dart:async';

import 'package:carservice_business/core/domain/system_session.dart';
import 'package:carservice_business/core/errors/app_error.dart';
import 'package:carservice_business/core/utils/result.dart';
import 'package:carservice_business/features/branches/domain/branch.dart' show BranchPinAddress;
import 'package:carservice_business/features/system/domain/system_models.dart';
import 'package:carservice_business/features/system/domain/system_repository.dart';

SystemTenantOwner owner({bool activated = true, String id = 'o1'}) => SystemTenantOwner(
  id: id,
  firstName: 'Дорж',
  lastName: 'Бат',
  phone: '99112233',
  email: 'owner@x.mn',
  activated: activated,
);

SystemTenantSummary summary(
  String id, {
  String name = 'Төв Авто',
  bool suspended = false,
  bool ownerActivated = true,
  bool isTest = false,
}) => SystemTenantSummary(
  id: id,
  name: name,
  registerNumber: '1234567',
  phone1: '99112233',
  email: 'shop@x.mn',
  plan: 'FREE',
  suspended: suspended,
  isTest: isTest,
  createdAt: DateTime.utc(2026, 11, 18),
  owner: owner(activated: ownerActivated),
);

SystemTenantDetail detail(
  String id, {
  String name = 'Төв Авто',
  bool suspended = false,
  bool ownerActivated = true,
  bool acceptsOnlineBooking = false,
  SystemTenantBranch? branch = const SystemTenantBranch(
    id: 'b1',
    name: 'Үндсэн салбар',
    phone: '70112233',
    city: 'Улаанбаатар',
    district: 'Баянзүрх',
    khoroo: '6-р хороо',
    address: 'Өнөр 12',
    latitude: 47.9,
    longitude: 106.9,
  ),
}) => SystemTenantDetail(
  id: id,
  slug: 'tuv-avto',
  name: name,
  registerNumber: '1234567',
  email: 'shop@x.mn',
  phone1: '99112233',
  phone2: '88112233',
  plan: 'FREE',
  suspended: suspended,
  isTest: false,
  acceptsOnlineBooking: acceptsOnlineBooking,
  createdAt: DateTime.utc(2026, 11, 18),
  owners: [owner(activated: ownerActivated)],
  primaryBranch: branch,
  branchCount: 2,
  employeeCount: 5,
);

AppError appError(String message, {int? status, String? code, Map<String, String>? fields, ErrorKind? kind}) => AppError(
  kind ?? ErrorKind.unknown,
  message,
  statusCode: status,
  code: code,
  fieldErrors: fields,
);

/// In-memory [SystemRepository]. Every call is recorded; results are plain
/// fields the test sets, and [hold] can park a call on a completer to test
/// races and in-flight states.
class FakeSystemRepository implements SystemRepository {
  FakeSystemRepository({this.pages = const [], SystemTenantDetail? tenant}) : tenant = tenant ?? detail('t1');

  SystemAdmin admin = const SystemAdmin(
    id: 'a1',
    email: 'staff@x.mn',
    firstName: 'Бат',
    lastName: 'Болд',
    kind: 'STAFF',
    permissions: [
      SystemPermission.tenantsView,
      SystemPermission.tenantsCreate,
      SystemPermission.tenantsEdit,
      SystemPermission.tenantsSuspend,
    ],
  );

  /// `listTenants` page 1, 2, … (the last has `hasNext: false`).
  List<List<SystemTenantSummary>> pages;
  int total = 0;
  AppError? listError;

  SystemTenantDetail tenant;
  AppError? getError;
  AppError? registerError;
  AppError? updateError;
  AppError? statusError;
  AppError? codeError;
  AppError? passwordError;
  String? lookupName;
  bool lookupFails = false;
  BranchPinAddress address = const BranchPinAddress(city: 'Улаанбаатар', district: 'Хан-Уул', khoroo: '3-р хороо', address: 'Зайсан');

  final listCalls = <({String? query, SystemTenantStatus? status, int page})>[];
  final registered = <SystemTenantDraft>[];
  final patches = <Map<String, Object?>>[];
  final passwordChanges = <({String current, String next})>[];
  final codeSent = <String>[];
  final lookups = <String>[];
  final addressCalls = <(double, double)>[];
  final statusCalls = <String>[];

  /// While set, `listTenants` waits for it (race tests).
  Completer<void>? holdList;
  Completer<void>? holdSuspend;

  @override
  Future<Result<SystemAdmin>> me() async => Ok(admin);

  @override
  Future<Result<void>> changePassword({required String currentPassword, required String newPassword}) async {
    passwordChanges.add((current: currentPassword, next: newPassword));
    final e = passwordError;
    return e == null ? const Ok<void>(null) : Err(e);
  }

  @override
  Future<Result<SystemTenantPage>> listTenants({
    String? query,
    SystemTenantStatus? status,
    int page = 1,
    int pageSize = 20,
  }) async {
    listCalls.add((query: query, status: status, page: page));
    final hold = holdList;
    if (hold != null) await hold.future;
    final e = listError;
    if (e != null) return Err(e);
    if (pages.isEmpty) return const Ok(SystemTenantPage(items: [], page: 1, hasNext: false, total: 0));
    final index = (page - 1).clamp(0, pages.length - 1);
    return Ok(
      SystemTenantPage(
        items: pages[index],
        page: page,
        hasNext: page < pages.length,
        total: total == 0 ? pages.fold<int>(0, (n, p) => n + p.length) : total,
      ),
    );
  }

  @override
  Future<Result<SystemTenantDetail>> getTenant(String id) async {
    final e = getError;
    return e == null ? Ok(tenant) : Err(e);
  }

  @override
  Future<Result<SystemTenantRegistered>> registerTenant(SystemTenantDraft draft) async {
    registered.add(draft);
    final e = registerError;
    if (e != null) return Err(e);
    return Ok(SystemTenantRegistered(tenant: detail('new1', name: draft.orgName, ownerActivated: false), ownerId: 'o1', ownerPhone: draft.phone));
  }

  @override
  Future<Result<SystemTenantUpdated>> updateTenant(String id, Map<String, Object?> patch) async {
    patches.add(patch);
    final e = updateError;
    if (e != null) return Err(e);
    return Ok(SystemTenantUpdated(tenant: tenant, changed: true));
  }

  @override
  Future<Result<SystemTenantDetail>> suspendTenant(String id) async {
    statusCalls.add('suspend');
    final hold = holdSuspend;
    if (hold != null) await hold.future;
    final e = statusError;
    if (e != null) return Err(e);
    tenant = detail(id, name: tenant.name, suspended: true);
    return Ok(tenant);
  }

  @override
  Future<Result<SystemTenantDetail>> activateTenant(String id) async {
    statusCalls.add('activate');
    final e = statusError;
    if (e != null) return Err(e);
    tenant = detail(id, name: tenant.name, suspended: false);
    return Ok(tenant);
  }

  @override
  Future<Result<SystemActivationSent>> sendActivationCode(String id) async {
    codeSent.add(id);
    final e = codeError;
    return e == null ? const Ok(SystemActivationSent(maskedPhone: '99***33')) : Err(e);
  }

  @override
  Future<Result<String?>> lookupRegisterName(String regno) async {
    lookups.add(regno);
    if (lookupFails) return Err(appError('x'));
    return Ok(lookupName);
  }

  @override
  Future<Result<BranchPinAddress>> addressAt(double lat, double lng) async {
    addressCalls.add((lat, lng));
    return Ok(address);
  }
}
