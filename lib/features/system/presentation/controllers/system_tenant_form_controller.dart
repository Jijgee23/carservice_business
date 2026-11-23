import 'dart:async';

import 'package:flutter/material.dart';

import 'package:carservice_business/core/errors/app_error.dart';
import 'package:carservice_business/core/utils/result.dart';
import 'package:carservice_business/core/utils/validators.dart';
import 'package:carservice_business/features/auth/presentation/controllers/signup_controller.dart'
    show RegnoKind, normalizeRegno, regnoKindOf;
import 'package:carservice_business/features/system/data/system_repository.dart';
import 'package:carservice_business/features/system/domain/system_models.dart';
import 'package:carservice_business/features/system/domain/system_repository.dart';

final _email = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

/// Field keys the form binds errors to (client checks and server
/// `fieldErrors` both land here).
abstract final class SystemFormField {
  static const name = 'name';
  static const registerNumber = 'registerNumber';
  static const phone = 'phone';
  static const phone2 = 'phone2';
  static const email = 'email';
  static const ownerName = 'ownerName';
  static const location = 'location';
  static const branchPhone = 'branchPhone';
  static const city = 'city';
  static const district = 'district';
  static const khoroo = 'khoroo';
  static const address = 'address';
}

/// Register a new tenant ([existing] null) or edit one's information.
///
/// Create sends the full draft (no password: the owner sets it with an SMS
/// code). Edit sends a PATCH of only what changed — the server leaves
/// unsent fields alone and never touches the owner's login phone / email.
class SystemTenantFormController extends ChangeNotifier {
  SystemTenantFormController({
    SystemRepository? repo,
    this.existing,
    this.lookupDebounce = const Duration(milliseconds: 400),
    this.addressDebounce = const Duration(milliseconds: 600),
  }) : _repo = repo ?? RemoteSystemRepository() {
    final e = existing;
    if (e != null) {
      nameCtrl.text = e.name;
      regnoCtrl.text = e.registerNumber;
      phoneCtrl.text = e.phone1;
      phone2Ctrl.text = e.phone2 ?? '';
      emailCtrl.text = e.email ?? '';
      acceptsOnlineBooking = e.acceptsOnlineBooking;
      final b = e.primaryBranch;
      if (b != null) {
        branchPhoneCtrl.text = b.phone ?? '';
        cityCtrl.text = b.city ?? '';
        districtCtrl.text = b.district ?? '';
        khorooCtrl.text = b.khoroo ?? '';
        addressCtrl.text = b.address ?? '';
        latitude = b.latitude;
        longitude = b.longitude;
      }
      // Existing data is the user's, not a lookup's: never overwritten.
      _nameEdited = true;
      _addressEdited = true;
    }
  }

  final SystemRepository _repo;
  SystemRepository get repository => _repo;
  final SystemTenantDetail? existing;
  final Duration lookupDebounce;
  final Duration addressDebounce;

  bool get isEdit => existing != null;

  final nameCtrl = TextEditingController();
  final regnoCtrl = TextEditingController();
  final phoneCtrl = TextEditingController();
  final phone2Ctrl = TextEditingController();
  final emailCtrl = TextEditingController();
  final ownerNameCtrl = TextEditingController();
  final branchPhoneCtrl = TextEditingController();
  final cityCtrl = TextEditingController();
  final districtCtrl = TextEditingController();
  final khorooCtrl = TextEditingController();
  final addressCtrl = TextEditingController();

  bool acceptsOnlineBooking = false;
  double? latitude;
  double? longitude;

  bool saving = false;
  bool lookingUp = false;
  bool lookupFound = false;
  bool resolvingAddress = false;
  Map<String, String> fieldErrors = const {};
  String? errorText;

  bool _nameEdited = false;
  bool _addressEdited = false;
  String? _lookedUp;
  Timer? _lookupTimer;
  Timer? _addressTimer;
  bool _disposed = false;

  RegnoKind? get regnoKind => regnoKindOf(regnoCtrl.text);

  /// A person-registered shop: the server takes the owner's name from the
  /// shop name, so there is no separate owner field.
  bool get isPerson => regnoKind == RegnoKind.person;

  bool get needsOwnerName => !isEdit && !isPerson;

  bool get hasLocation => latitude != null && longitude != null;

  String? error(String field) => fieldErrors[field];

  // ─── Field events ──────────────────────────────────────────────────────────

  void clearError(String field) {
    if (!fieldErrors.containsKey(field) && errorText == null) return;
    fieldErrors = Map.of(fieldErrors)..remove(field);
    errorText = null;
    _notify();
  }

  void onNameChanged() {
    _nameEdited = true;
    clearError(SystemFormField.name);
  }

  void onAddressEdited(String field) {
    _addressEdited = true;
    clearError(field);
  }

  void setAcceptsOnlineBooking(bool value) {
    acceptsOnlineBooking = value;
    errorText = null;
    _notify();
  }

  /// Regno typed: once it is a valid number, fill the registered name from
  /// eBarimt (create only, and only while the name was not typed by hand).
  void onRegnoChanged() {
    clearError(SystemFormField.registerNumber);
    lookupFound = false;
    _lookupTimer?.cancel();
    if (isEdit) return;
    final regno = normalizeRegno(regnoCtrl.text);
    if (regnoKindOf(regno) == null) {
      lookingUp = false;
      _notify();
      return;
    }
    if (regno == _lookedUp) {
      _notify();
      return;
    }
    lookingUp = true;
    _notify();
    _lookupTimer = Timer(lookupDebounce, () => _lookup(regno));
  }

  Future<void> _lookup(String regno) async {
    final result = await _repo.lookupRegisterName(regno);
    if (_disposed || normalizeRegno(regnoCtrl.text) != regno) return;
    lookingUp = false;
    switch (result) {
      case Ok(:final value):
        _lookedUp = regno;
        lookupFound = value != null;
        if (value != null && !_nameEdited) {
          nameCtrl.text = value;
          clearError(SystemFormField.name);
        }
      case Err():
        _lookedUp = null; // a later keystroke may retry
    }
    _notify();
  }

  /// The map pin moved: keep it and, once it rests, look up its address.
  void setLocation(double lat, double lng) {
    latitude = double.parse(lat.toStringAsFixed(6));
    longitude = double.parse(lng.toStringAsFixed(6));
    clearError(SystemFormField.location);
    _addressTimer?.cancel();
    resolvingAddress = true;
    _notify();
    _addressTimer = Timer(addressDebounce, _resolveAddress);
  }

  Future<void> _resolveAddress() async {
    final lat = latitude;
    final lng = longitude;
    if (lat == null || lng == null) return;
    final result = await _repo.addressAt(lat, lng);
    if (_disposed || lat != latitude || lng != longitude) return;
    resolvingAddress = false;
    if (result case Ok(:final value) when !_addressEdited) {
      cityCtrl.text = value.city;
      districtCtrl.text = value.district;
      khorooCtrl.text = value.khoroo;
      addressCtrl.text = value.address;
    }
    _notify();
  }

  // ─── Validation ────────────────────────────────────────────────────────────

  String get _phone1 => normalizePhone(phoneCtrl.text) ?? '';

  Map<String, String> _validate() {
    final errors = <String, String>{};
    if (nameCtrl.text.trim().isEmpty) {
      errors[SystemFormField.name] = isPerson ? 'Овог нэрийг оруулна уу.' : 'Нэрийг оруулна уу.';
    }
    if (regnoKindOf(regnoCtrl.text) == null) {
      errors[SystemFormField.registerNumber] =
          'Регистр буруу: байгууллага бол 7 оронтой тоо, хувь хүн бол 2 үсэг + 8 цифр (ж: ҮҮ99993333).';
    }
    if (_phone1.isEmpty) errors[SystemFormField.phone] = 'Утасны дугаар 8 оронтой тоо байх ёстой.';
    final phone2 = phone2Ctrl.text.trim();
    if (isEdit && phone2.isNotEmpty && normalizePhone(phone2) == null) {
      errors[SystemFormField.phone2] = 'Утасны дугаар 8 оронтой тоо байх ёстой.';
    }
    final email = emailCtrl.text.trim();
    if (email.isNotEmpty && !_email.hasMatch(email)) errors[SystemFormField.email] = 'Имэйл хаяг буруу.';
    if (needsOwnerName && ownerNameCtrl.text.trim().isEmpty) {
      errors[SystemFormField.ownerName] = 'Эзний овог нэрийг оруулна уу.';
    }
    final branchPhone = branchPhoneCtrl.text.trim();
    if (isEdit && branchPhone.isNotEmpty && normalizePhone(branchPhone) == null) {
      errors[SystemFormField.branchPhone] = 'Утасны дугаар 8 оронтой тоо байх ёстой.';
    }
    if (!isEdit && !hasLocation) errors[SystemFormField.location] = 'Газрын зураг дээр байршлаа тэмдэглэнэ үү.';
    return errors;
  }

  // ─── Create ────────────────────────────────────────────────────────────────

  SystemTenantDraft _draft() => SystemTenantDraft(
    orgName: nameCtrl.text.trim(),
    registerNumber: normalizeRegno(regnoCtrl.text),
    phone: _phone1,
    email: emailCtrl.text.trim(),
    ownerName: needsOwnerName ? ownerNameCtrl.text.trim() : null,
    latitude: latitude!,
    longitude: longitude!,
    city: cityCtrl.text.trim(),
    district: districtCtrl.text.trim(),
    khoroo: khorooCtrl.text.trim(),
    address: addressCtrl.text.trim(),
  );

  /// Registers the tenant; null on a validation / server error (the form
  /// then shows [fieldErrors] / [errorText]).
  Future<SystemTenantRegistered?> submitCreate() async {
    assert(!isEdit);
    if (saving || !_checkClient()) return null;
    _setSaving(true);
    final result = await _repo.registerTenant(_draft());
    if (_disposed) return result.valueOrNull;
    _setSaving(false);
    return switch (result) {
      Ok(:final value) => value,
      Err(:final error) => _fail(error),
    };
  }

  // ─── Edit ──────────────────────────────────────────────────────────────────

  /// Only the fields that differ from [existing]; empty = nothing to save.
  Map<String, Object?> buildPatch() {
    final e = existing!;
    final patch = <String, Object?>{};
    final name = nameCtrl.text.trim();
    if (name != e.name) patch['name'] = name;
    final regno = normalizeRegno(regnoCtrl.text);
    if (regno != e.registerNumber) patch['registerNumber'] = regno;
    final email = emailCtrl.text.trim();
    if (email != (e.email ?? '')) patch['email'] = email; // '' clears it
    if (_phone1 != (normalizePhone(e.phone1) ?? e.phone1)) patch['phone1'] = _phone1;
    final phone2 = phone2Ctrl.text.trim();
    final phone2Now = phone2.isEmpty ? '' : (normalizePhone(phone2) ?? phone2);
    if (phone2Now != (e.phone2 ?? '')) patch['phone2'] = phone2Now;
    if (acceptsOnlineBooking != e.acceptsOnlineBooking) patch['acceptsOnlineBooking'] = acceptsOnlineBooking;

    final b = e.primaryBranch;
    if (b != null) {
      final branch = <String, Object?>{};
      void text(String key, TextEditingController c, String? before) {
        final now = c.text.trim();
        if (now != (before ?? '')) branch[key] = now; // '' clears it
      }

      final bp = branchPhoneCtrl.text.trim();
      final bpNow = bp.isEmpty ? '' : (normalizePhone(bp) ?? bp);
      if (bpNow != (b.phone ?? '')) branch['phone'] = bpNow;
      text('city', cityCtrl, b.city);
      text('district', districtCtrl, b.district);
      text('khoroo', khorooCtrl, b.khoroo);
      text('address', addressCtrl, b.address);
      // The server wants latitude + longitude together.
      if ((latitude != b.latitude || longitude != b.longitude) && hasLocation) {
        branch['latitude'] = latitude;
        branch['longitude'] = longitude;
      }
      if (branch.isNotEmpty) patch['branch'] = branch;
    }
    return patch;
  }

  bool get hasChanges => isEdit && buildPatch().isNotEmpty;

  /// Saves the changes; null on error. A no-change save returns the
  /// unchanged tenant (`changed == false`) without calling the server.
  Future<SystemTenantUpdated?> submitEdit() async {
    assert(isEdit);
    if (saving || !_checkClient()) return null;
    final patch = buildPatch();
    if (patch.isEmpty) return SystemTenantUpdated(tenant: existing!, changed: false);
    _setSaving(true);
    final result = await _repo.updateTenant(existing!.id, patch);
    if (_disposed) return result.valueOrNull;
    _setSaving(false);
    return switch (result) {
      Ok(:final value) => value,
      Err(:final error) => _fail(error),
    };
  }

  // ─── Shared ────────────────────────────────────────────────────────────────

  bool _checkClient() {
    final errors = _validate();
    errorText = null;
    fieldErrors = errors;
    _notify();
    return errors.isEmpty;
  }

  T? _fail<T>(AppError error) {
    fieldErrors = mapServerFieldErrors(error.fieldErrors, isPerson: isPerson);
    errorText = fieldErrors.isEmpty || error.code == SystemErrorCodes.plan ? error.display : null;
    _notify();
    return null;
  }

  /// Server `fieldErrors` keys (signup validator + PATCH) → [SystemFormField].
  static Map<String, String> mapServerFieldErrors(Map<String, String>? server, {required bool isPerson}) {
    if (server == null) return const {};
    final out = <String, String>{};
    for (final entry in server.entries) {
      final key = switch (entry.key) {
        'orgName' || 'name' => SystemFormField.name,
        'firstName' || 'lastName' => isPerson ? SystemFormField.name : SystemFormField.ownerName,
        'ownerName' => SystemFormField.ownerName,
        'registerNumber' => SystemFormField.registerNumber,
        'phone' || 'phone1' || 'adminPhone' => SystemFormField.phone,
        'phone2' => SystemFormField.phone2,
        'orgEmail' || 'email' || 'adminEmail' => SystemFormField.email,
        'latitude' || 'longitude' || 'branch.latitude' || 'branch.longitude' => SystemFormField.location,
        'branch.phone' => SystemFormField.branchPhone,
        'branch.city' || 'city' => SystemFormField.city,
        'branch.district' || 'district' => SystemFormField.district,
        'branch.khoroo' || 'khoroo' => SystemFormField.khoroo,
        'branch.address' || 'address' => SystemFormField.address,
        _ => '_',
      };
      out.putIfAbsent(key, () => entry.value);
    }
    return out;
  }

  void _setSaving(bool v) {
    saving = v;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _lookupTimer?.cancel();
    _addressTimer?.cancel();
    for (final c in [
      nameCtrl,
      regnoCtrl,
      phoneCtrl,
      phone2Ctrl,
      emailCtrl,
      ownerNameCtrl,
      branchPhoneCtrl,
      cityCtrl,
      districtCtrl,
      khorooCtrl,
      addressCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }
}
