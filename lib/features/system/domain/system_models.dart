// Models of the system realm's tenant management (`/api/v1/system/tenants/**`).
// The server deliberately sends no revenue, credit, plan billing, orders or
// passwords to System staff — nothing of that is modelled here either.

String? _str(Object? v) {
  final s = v?.toString().trim();
  return s == null || s.isEmpty ? null : s;
}

class SystemTenantOwner {
  const SystemTenantOwner({
    required this.id,
    required this.firstName,
    required this.lastName,
    required this.phone,
    this.email,
    required this.activated,
  });

  factory SystemTenantOwner.fromJson(Object? json) {
    final j = json is Map ? json : const {};
    return SystemTenantOwner(
      id: j['id']?.toString() ?? '',
      firstName: j['firstName']?.toString() ?? '',
      lastName: j['lastName']?.toString() ?? '',
      phone: j['phone']?.toString() ?? '',
      email: _str(j['email']),
      activated: j['activated'] == true,
    );
  }

  final String id;
  final String firstName;
  final String lastName;
  final String phone;
  final String? email;

  /// False until the owner sets a password with the SMS code.
  final bool activated;

  String get fullName => '$lastName $firstName'.trim();
}

class SystemTenantSummary {
  const SystemTenantSummary({
    required this.id,
    required this.name,
    required this.registerNumber,
    required this.phone1,
    this.email,
    required this.plan,
    required this.suspended,
    required this.isTest,
    this.createdAt,
    this.owner,
  });

  factory SystemTenantSummary.fromJson(Object? json) {
    final j = json is Map ? json : const {};
    return SystemTenantSummary(
      id: j['id']?.toString() ?? '',
      name: j['name']?.toString() ?? '',
      registerNumber: j['registerNumber']?.toString() ?? '',
      phone1: j['phone1']?.toString() ?? '',
      email: _str(j['email']),
      plan: j['plan']?.toString() ?? '',
      suspended: j['suspended'] == true,
      isTest: j['isTest'] == true,
      createdAt: DateTime.tryParse(j['createdAt']?.toString() ?? ''),
      owner: j['owner'] is Map ? SystemTenantOwner.fromJson(j['owner']) : null,
    );
  }

  final String id;
  final String name;
  final String registerNumber;
  final String phone1;
  final String? email;
  final String plan;
  final bool suspended;
  final bool isTest;
  final DateTime? createdAt;
  final SystemTenantOwner? owner;

  /// The owner still has to activate by SMS code.
  bool get ownerPending => owner != null && !owner!.activated;
}

class SystemTenantBranch {
  const SystemTenantBranch({
    required this.id,
    required this.name,
    this.phone,
    this.city,
    this.district,
    this.khoroo,
    this.address,
    this.latitude,
    this.longitude,
  });

  factory SystemTenantBranch.fromJson(Object? json) {
    final j = json is Map ? json : const {};
    return SystemTenantBranch(
      id: j['id']?.toString() ?? '',
      name: j['name']?.toString() ?? '',
      phone: _str(j['phone']),
      city: _str(j['city']),
      district: _str(j['district']),
      khoroo: _str(j['khoroo']),
      address: _str(j['address']),
      latitude: (j['latitude'] as num?)?.toDouble(),
      longitude: (j['longitude'] as num?)?.toDouble(),
    );
  }

  final String id;
  final String name;
  final String? phone;
  final String? city;
  final String? district;
  final String? khoroo;
  final String? address;
  final double? latitude;
  final double? longitude;

  bool get hasLocation => latitude != null && longitude != null;

  /// "Улаанбаатар, Баянзүрх, 6-р хороо, Өнөр 12"; null when nothing is set.
  String? get addressLine {
    final parts = [city, district, khoroo, address].whereType<String>().toList();
    return parts.isEmpty ? null : parts.join(', ');
  }
}

class SystemTenantDetail {
  const SystemTenantDetail({
    required this.id,
    required this.slug,
    required this.name,
    required this.registerNumber,
    this.email,
    required this.phone1,
    this.phone2,
    this.logoUrl,
    required this.plan,
    required this.suspended,
    required this.isTest,
    required this.acceptsOnlineBooking,
    this.createdAt,
    this.owners = const [],
    this.primaryBranch,
    this.branchCount = 0,
    this.employeeCount = 0,
  });

  factory SystemTenantDetail.fromJson(Object? json) {
    final j = json is Map ? json : const {};
    final owners = j['owners'];
    return SystemTenantDetail(
      id: j['id']?.toString() ?? '',
      slug: j['slug']?.toString() ?? '',
      name: j['name']?.toString() ?? '',
      registerNumber: j['registerNumber']?.toString() ?? '',
      email: _str(j['email']),
      phone1: j['phone1']?.toString() ?? '',
      phone2: _str(j['phone2']),
      logoUrl: _str(j['logoUrl']),
      plan: j['plan']?.toString() ?? '',
      suspended: j['suspended'] == true,
      isTest: j['isTest'] == true,
      acceptsOnlineBooking: j['acceptsOnlineBooking'] == true,
      createdAt: DateTime.tryParse(j['createdAt']?.toString() ?? ''),
      owners: owners is List ? [for (final o in owners) SystemTenantOwner.fromJson(o)] : const [],
      primaryBranch: j['primaryBranch'] is Map ? SystemTenantBranch.fromJson(j['primaryBranch']) : null,
      branchCount: (j['branchCount'] as num?)?.toInt() ?? 0,
      employeeCount: (j['employeeCount'] as num?)?.toInt() ?? 0,
    );
  }

  final String id;
  final String slug;
  final String name;
  final String registerNumber;
  final String? email;
  final String phone1;
  final String? phone2;
  final String? logoUrl;
  final String plan;
  final bool suspended;
  final bool isTest;
  final bool acceptsOnlineBooking;
  final DateTime? createdAt;
  final List<SystemTenantOwner> owners;
  final SystemTenantBranch? primaryBranch;
  final int branchCount;
  final int employeeCount;

  SystemTenantOwner? get owner => owners.isEmpty ? null : owners.first;

  /// Some owner still has to activate by SMS code.
  bool get ownerPending => owners.any((o) => !o.activated);
}

class SystemTenantPage {
  const SystemTenantPage({required this.items, required this.page, required this.hasNext, required this.total});

  final List<SystemTenantSummary> items;
  final int page;
  final bool hasNext;
  final int total;
}

/// Active / suspended filter of the tenant list; null = all.
enum SystemTenantStatus {
  active('active'),
  suspended('suspended');

  const SystemTenantStatus(this.apiValue);
  final String apiValue;
}

/// `POST /system/tenants` body. No password: the owner sets it with the SMS
/// code. [ownerName] is required for an organisation; for a person-registered
/// shop the server takes the name from [orgName] and ignores it.
class SystemTenantDraft {
  const SystemTenantDraft({
    required this.orgName,
    required this.registerNumber,
    required this.phone,
    this.email,
    this.ownerName,
    required this.latitude,
    required this.longitude,
    this.city,
    this.district,
    this.khoroo,
    this.address,
  });

  final String orgName;
  final String registerNumber;
  final String phone;
  final String? email;
  final String? ownerName;
  final double latitude;
  final double longitude;
  final String? city;
  final String? district;
  final String? khoroo;
  final String? address;

  Map<String, Object?> toJson() => {
    'orgName': orgName,
    'registerNumber': registerNumber,
    'phone': phone,
    if (email != null && email!.isNotEmpty) 'email': email,
    if (ownerName != null && ownerName!.isNotEmpty) 'ownerName': ownerName,
    'latitude': latitude,
    'longitude': longitude,
    if (city != null && city!.isNotEmpty) 'city': city,
    if (district != null && district!.isNotEmpty) 'district': district,
    if (khoroo != null && khoroo!.isNotEmpty) 'khoroo': khoroo,
    if (address != null && address!.isNotEmpty) 'address': address,
  };
}

class SystemTenantRegistered {
  const SystemTenantRegistered({required this.tenant, required this.ownerId, required this.ownerPhone});

  final SystemTenantDetail tenant;
  final String ownerId;
  final String ownerPhone;
}

/// Result of `PATCH /system/tenants/{id}`: [changed] is false when nothing
/// differed (no audit row was written).
class SystemTenantUpdated {
  const SystemTenantUpdated({required this.tenant, required this.changed});

  final SystemTenantDetail tenant;
  final bool changed;
}

class SystemActivationSent {
  const SystemActivationSent({required this.maskedPhone});

  final String? maskedPhone;
}

/// Server `code`s the screens branch on.
abstract final class SystemErrorCodes {
  static const throttled = 'THROTTLED';
  static const alreadyActive = 'ALREADY_ACTIVE';
  static const smsFailed = 'SMS_FAILED';
  static const plan = 'PLAN';
  static const conflict = 'CONFLICT';
  static const validation = 'VALIDATION';
}

/// Permission codes of the system realm.
abstract final class SystemPermission {
  static const tenantsView = 'tenants.view';
  static const tenantsCreate = 'tenants.create';
  static const tenantsEdit = 'tenants.edit';
  static const tenantsSuspend = 'tenants.suspend';
}
