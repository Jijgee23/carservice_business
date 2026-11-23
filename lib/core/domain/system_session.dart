/// The platform admin / «System ажилтан» who signed in through the system
/// realm (`/api/v1/system/*`). Not a tenant [User]: no tenant, no role id —
/// the server answers with the permission codes it will enforce on every call.
class SystemAdmin {
  const SystemAdmin({
    required this.id,
    required this.email,
    required this.firstName,
    required this.lastName,
    required this.kind,
    required this.permissions,
  });

  factory SystemAdmin.fromJson(Object? json) {
    final j = json is Map ? json : const {};
    final permissions = j['permissions'];
    return SystemAdmin(
      id: j['id']?.toString() ?? '',
      email: j['email']?.toString() ?? '',
      firstName: j['firstName']?.toString() ?? '',
      lastName: j['lastName']?.toString() ?? '',
      kind: j['kind']?.toString() ?? 'STAFF',
      permissions: permissions is List ? [for (final p in permissions) p.toString()] : const [],
    );
  }

  final String id;
  final String email;
  final String firstName;
  final String lastName;

  /// `ROOT` (platform admin) or `STAFF` (System ажилтан).
  final String kind;
  final List<String> permissions;

  bool get isRoot => kind == 'ROOT';

  String get fullName => '$lastName $firstName'.trim();

  /// Mirrors the server's fail-closed check: only a listed code is granted.
  /// The server re-checks on every request; this only hides what would 403.
  bool can(String permission) => permissions.contains(permission);

  Map<String, Object?> toJson() => {
    'id': id,
    'email': email,
    'firstName': firstName,
    'lastName': lastName,
    'kind': kind,
    'permissions': permissions,
  };

  SystemAdmin copyWith({List<String>? permissions}) => SystemAdmin(
    id: id,
    email: email,
    firstName: firstName,
    lastName: lastName,
    kind: kind,
    permissions: permissions ?? this.permissions,
  );
}

/// One signed-in system session: the admin plus the rotating token pair.
class SystemSession {
  const SystemSession({required this.accessToken, required this.refreshToken, required this.admin});

  final String accessToken;
  final String refreshToken;
  final SystemAdmin admin;

  SystemSession withTokens({required String accessToken, required String refreshToken}) =>
      SystemSession(accessToken: accessToken, refreshToken: refreshToken, admin: admin);

  Map<String, Object?> toJson() => {
    'accessToken': accessToken,
    'refreshToken': refreshToken,
    'admin': admin.toJson(),
  };

  /// Null for anything that is not a complete session — a corrupt stored
  /// value must read as "signed out", never crash start-up.
  static SystemSession? tryParse(Object? json) {
    if (json is! Map) return null;
    final access = json['accessToken'];
    final refresh = json['refreshToken'];
    final admin = json['admin'];
    if (access is! String || access.isEmpty || refresh is! String || refresh.isEmpty || admin is! Map) {
      return null;
    }
    final parsed = SystemAdmin.fromJson(admin);
    if (parsed.id.isEmpty) return null;
    return SystemSession(accessToken: access, refreshToken: refresh, admin: parsed);
  }

  /// A login / refresh-style reply: `{ admin?, accessToken, refreshToken }`.
  /// [previous] supplies the admin when the reply carries none (refresh).
  static SystemSession? fromAuthReply(Map<dynamic, dynamic> data, {SystemSession? previous}) {
    final access = data['accessToken'];
    final refresh = data['refreshToken'];
    if (access is! String || access.isEmpty || refresh is! String || refresh.isEmpty) return null;
    final adminJson = data['admin'];
    final admin = adminJson is Map ? SystemAdmin.fromJson(adminJson) : previous?.admin;
    if (admin == null || admin.id.isEmpty) return null;
    return SystemSession(accessToken: access, refreshToken: refresh, admin: admin);
  }
}
