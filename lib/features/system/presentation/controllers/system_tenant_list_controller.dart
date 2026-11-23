import 'package:flutter/foundation.dart';

import 'package:carservice_business/core/errors/app_error.dart';
import 'package:carservice_business/core/utils/async_value.dart';
import 'package:carservice_business/core/utils/result.dart';
import 'package:carservice_business/features/system/data/system_repository.dart';
import 'package:carservice_business/features/system/domain/system_models.dart';
import 'package:carservice_business/features/system/domain/system_repository.dart';

/// «Харилцагчид» list: server-side search + active/suspended filter, paged
/// ("load more" on scroll). A reload keeps the previous rows on failure; a
/// response that arrives after the query changed is dropped (generation).
class SystemTenantListController extends ChangeNotifier {
  SystemTenantListController({SystemRepository? repo, this.pageSize = 20}) : _repo = repo ?? RemoteSystemRepository();

  final SystemRepository _repo;
  SystemRepository get repository => _repo;
  final int pageSize;

  AsyncValue<List<SystemTenantSummary>> state = const AsyncLoading();
  String query = '';
  SystemTenantStatus? status;
  int total = 0;
  bool hasNext = false;
  bool loadingMore = false;

  /// A failed "load more" (the rows already shown stay).
  AppError? loadMoreError;

  int _page = 1;
  int _generation = 0;
  bool _disposed = false;

  List<SystemTenantSummary> get tenants => state.valueOrNull ?? const [];

  /// Number of non-default filters, for the filter badge.
  int get activeFilters => status == null ? 0 : 1;

  Future<void> load() async {
    final gen = ++_generation;
    loadingMore = false;
    loadMoreError = null;
    if (state is! AsyncData) {
      state = const AsyncLoading();
      _notify();
    }
    final result = await _repo.listTenants(query: query, status: status, page: 1, pageSize: pageSize);
    if (gen != _generation || _disposed) return;
    switch (result) {
      case Ok(:final value):
        _page = value.page;
        hasNext = value.hasNext;
        total = value.total;
        state = AsyncData(value.items);
      case Err(:final error):
        if (state is! AsyncData) state = AsyncError(error);
    }
    _notify();
  }

  Future<void> loadMore() async {
    if (loadingMore || !hasNext || state is! AsyncData) return;
    final gen = _generation;
    loadingMore = true;
    loadMoreError = null;
    _notify();
    final result = await _repo.listTenants(query: query, status: status, page: _page + 1, pageSize: pageSize);
    if (gen != _generation || _disposed) return;
    loadingMore = false;
    switch (result) {
      case Ok(:final value):
        _page = value.page;
        hasNext = value.hasNext;
        total = value.total;
        // A tenant registered meanwhile shifts the pages: keep ids unique.
        final seen = {for (final t in tenants) t.id};
        state = AsyncData([...tenants, for (final t in value.items) if (seen.add(t.id)) t]);
      case Err(:final error):
        loadMoreError = error;
    }
    _notify();
  }

  /// Re-queries from page 1 when the text actually changed.
  Future<void> setQuery(String value) {
    final next = value.trim();
    if (next == query) return Future.value();
    query = next;
    return load();
  }

  Future<void> setStatus(SystemTenantStatus? value) {
    if (value == status) return Future.value();
    status = value;
    return load();
  }

  /// Puts an edited / suspended tenant's fresh data back into the row, so a
  /// return from the detail screen needs no full reload.
  void applyDetail(SystemTenantDetail d) {
    final rows = tenants;
    final i = rows.indexWhere((t) => t.id == d.id);
    if (i < 0) return;
    final old = rows[i];
    final next = SystemTenantSummary(
      id: old.id,
      name: d.name,
      registerNumber: d.registerNumber,
      phone1: d.phone1,
      email: d.email,
      plan: old.plan,
      suspended: d.suspended,
      isTest: old.isTest,
      createdAt: old.createdAt,
      owner: d.owner ?? old.owner,
    );
    state = AsyncData([...rows.sublist(0, i), next, ...rows.sublist(i + 1)]);
    _notify();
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
