import 'package:flutter/material.dart';

import 'package:carservice_business/core/utils/result.dart';
import 'package:carservice_business/features/system/data/system_repository.dart';
import 'package:carservice_business/features/system/domain/system_repository.dart';

/// Change the signed-in system admin's own password (`PUT system/me/password`).
/// The server signs every other device out and hands this one a new token
/// pair, which the repository stores.
class SystemPasswordController extends ChangeNotifier {
  SystemPasswordController({SystemRepository? repo}) : _repo = repo ?? RemoteSystemRepository();

  static const minLength = 8;

  final SystemRepository _repo;
  final currentCtrl = TextEditingController();
  final newCtrl = TextEditingController();
  final confirmCtrl = TextEditingController();

  bool saving = false;
  Map<String, String> fieldErrors = const {};
  String? errorText;
  bool _disposed = false;

  String? error(String field) => fieldErrors[field];

  void clearError(String field) {
    if (!fieldErrors.containsKey(field) && errorText == null) return;
    fieldErrors = Map.of(fieldErrors)..remove(field);
    errorText = null;
    _notify();
  }

  /// True once the password was changed.
  Future<bool> submit() async {
    if (saving) return false;
    final errors = <String, String>{};
    if (currentCtrl.text.isEmpty) errors['currentPassword'] = 'Одоогийн нууц үгээ оруулна уу.';
    if (newCtrl.text.length < minLength) {
      errors['newPassword'] = 'Нууц үг хамгийн багадаа $minLength тэмдэгт байх ёстой.';
    } else if (newCtrl.text == currentCtrl.text) {
      errors['newPassword'] = 'Шинэ нууц үг одоогийнхоос өөр байх ёстой.';
    }
    if (confirmCtrl.text != newCtrl.text) errors['confirmPassword'] = 'Нууц үг таарахгүй байна.';
    errorText = null;
    fieldErrors = errors;
    if (errors.isNotEmpty) {
      _notify();
      return false;
    }

    saving = true;
    _notify();
    final result = await _repo.changePassword(currentPassword: currentCtrl.text, newPassword: newCtrl.text);
    if (_disposed) return result is Ok;
    saving = false;
    switch (result) {
      case Ok():
        _notify();
        return true;
      case Err(:final error):
        fieldErrors = {
          if (error.fieldErrors?['currentPassword'] != null) 'currentPassword': error.fieldErrors!['currentPassword']!,
          if (error.fieldErrors?['newPassword'] != null) 'newPassword': error.fieldErrors!['newPassword']!,
        };
        // 422 PASSWORD_INVALID names the field; anything else (429, network)
        // is a banner.
        errorText = fieldErrors.isEmpty ? error.display : null;
        _notify();
        return false;
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    currentCtrl.dispose();
    newCtrl.dispose();
    confirmCtrl.dispose();
    super.dispose();
  }
}
