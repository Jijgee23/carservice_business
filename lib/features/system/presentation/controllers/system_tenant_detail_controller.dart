import 'package:flutter/foundation.dart';

import 'package:carservice_business/core/errors/app_error.dart';
import 'package:carservice_business/core/utils/async_value.dart';
import 'package:carservice_business/core/utils/result.dart';
import 'package:carservice_business/features/system/data/system_repository.dart';
import 'package:carservice_business/features/system/domain/system_models.dart';
import 'package:carservice_business/features/system/domain/system_repository.dart';

/// One tenant's detail plus its three actions (suspend, activate, text the
/// owner an activation code). Only one action runs at a time ([busy]); the
/// screen shows the returned [Result] as a toast.
class SystemTenantDetailController extends ChangeNotifier {
  SystemTenantDetailController({required this.tenantId, SystemRepository? repo}) : _repo = repo ?? RemoteSystemRepository();

  final String tenantId;
  final SystemRepository _repo;
  SystemRepository get repository => _repo;

  AsyncValue<SystemTenantDetail> state = const AsyncLoading();
  bool busy = false;
  bool _disposed = false;
  int _generation = 0;

  SystemTenantDetail? get tenant => state.valueOrNull;

  Future<void> load() async {
    final gen = ++_generation;
    if (state is! AsyncData) {
      state = const AsyncLoading();
      _notify();
    }
    final result = await _repo.getTenant(tenantId);
    if (gen != _generation || _disposed) return;
    switch (result) {
      case Ok(:final value):
        state = AsyncData(value);
      case Err(:final error):
        if (state is! AsyncData) state = AsyncError(error);
    }
    _notify();
  }

  /// Adopts a tenant the edit screen just saved.
  void adopt(SystemTenantDetail value) {
    _generation++;
    state = AsyncData(value);
    _notify();
  }

  Future<Result<SystemTenantDetail>> suspend() => _status(_repo.suspendTenant);

  Future<Result<SystemTenantDetail>> activate() => _status(_repo.activateTenant);

  Future<Result<SystemTenantDetail>> _status(Future<Result<SystemTenantDetail>> Function(String id) run) async {
    if (busy) return const Err(AppError(ErrorKind.unknown, 'Үйлдэл хийгдэж байна.'));
    busy = true;
    _notify();
    final result = await run(tenantId);
    busy = false;
    if (!_disposed) {
      if (result case Ok(:final value)) {
        _generation++;
        state = AsyncData(value);
      }
      _notify();
    }
    return result;
  }

  Future<Result<SystemActivationSent>> sendActivationCode() async {
    if (busy) return const Err(AppError(ErrorKind.unknown, 'Үйлдэл хийгдэж байна.'));
    busy = true;
    _notify();
    final result = await _repo.sendActivationCode(tenantId);
    busy = false;
    _notify();
    return result;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
