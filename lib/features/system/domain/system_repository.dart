import 'package:carservice_business/core/domain/system_session.dart';
import 'package:carservice_business/core/utils/result.dart';
import 'package:carservice_business/features/branches/domain/branch.dart' show BranchPinAddress;
import 'package:carservice_business/features/system/domain/system_models.dart';

/// System-realm API (`app/api/v1/system/**`). Permissions are enforced
/// server-side on every call; the app only hides what would answer 403.
abstract interface class SystemRepository {
  /// `GET system/me` — fresh permissions (the server re-reads them per call).
  Future<Result<SystemAdmin>> me();

  /// `PUT system/me/password`. The server signs every other device out and
  /// answers a NEW token pair for this one — stored by the implementation.
  Future<Result<void>> changePassword({required String currentPassword, required String newPassword});

  /// `GET system/tenants` — [page] starts at 1.
  Future<Result<SystemTenantPage>> listTenants({
    String? query,
    SystemTenantStatus? status,
    int page = 1,
    int pageSize = 20,
  });

  Future<Result<SystemTenantDetail>> getTenant(String id);

  /// `POST system/tenants` — 409/422 arrive as an `AppError` with `fieldErrors`.
  Future<Result<SystemTenantRegistered>> registerTenant(SystemTenantDraft draft);

  /// `PATCH system/tenants/{id}` — [patch] holds only the changed fields
  /// (see the API docs: `name`, `registerNumber`, `email`, `phone1`, `phone2`,
  /// `acceptsOnlineBooking`, `branch{…}`).
  Future<Result<SystemTenantUpdated>> updateTenant(String id, Map<String, Object?> patch);

  Future<Result<SystemTenantDetail>> suspendTenant(String id);

  Future<Result<SystemTenantDetail>> activateTenant(String id);

  /// `POST system/tenants/{id}/owner/activation-code` — texts the owner.
  Future<Result<SystemActivationSent>> sendActivationCode(String id);

  /// Public `GET auth/signup/lookup?regno=` — the registered name, or null.
  Future<Result<String?>> lookupRegisterName(String regno);

  /// Public `GET auth/signup/address?lat=&lng=`.
  Future<Result<BranchPinAddress>> addressAt(double lat, double lng);
}
