import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:carservice_business/app/theme/app_theme.dart';
import 'package:carservice_business/core/domain/user.dart';
import 'package:carservice_business/core/services/auth_storage.dart';
import 'package:carservice_business/core/utils/async_value.dart';
import 'package:carservice_business/core/widgets/adaptive/adaptive.dart';
import 'package:carservice_business/core/widgets/common/common_widgets.dart';
import 'package:carservice_business/core/widgets/filter_pill.dart';
import 'package:carservice_business/core/widgets/list_search_bar.dart';
import 'package:carservice_business/features/customers/domain/customers_repository.dart';
import 'package:carservice_business/features/customers/domain/customer.dart';
import 'package:carservice_business/features/customers/presentation/controllers/customer_list_controller.dart';
import 'package:carservice_business/features/customers/presentation/screens/customer_broadcast_screen.dart';
import 'package:carservice_business/features/customers/presentation/screens/customer_detail_screen.dart';
import 'package:carservice_business/features/customers/presentation/widgets/customer_list_widgets.dart';
import 'package:carservice_business/core/navigation/app_nav.dart';
import 'package:carservice_business/features/orders/presentation/screens/new_customer_sheet.dart';

/// The customer tab of `search_screen.dart`'s `SearchScreen`, split into its
/// own file — P3-F2 — so it can take an injectable [controller] for tests.
/// Its sibling `VehicleSearchTab` was migrated the same way in the `P3-F3`
/// follow-up, leaving `search_screen.dart` as just a tab bar.
///
/// Migrated onto [CustomerListController]: server-side pagination and `q`
/// filter, the shared `AsyncStateView` for loading/empty/error states, and
/// the controller's own debounce — replacing the hand-rolled `Timer` and the
/// direct `DiagnosticService.searchCustomers` call the legacy tab used. The
/// tab now shows the full, paginated customer list by default (a
/// first-class list, not just a search box) and narrows it via `q` as the
/// user types, composing with — rather than replacing — the previous
/// "type to search" affordance.
///
/// Navigation opens the rebuilt `CustomerDetailScreen` (P3-F4) by id. The
/// legacy adapter method that used to convert [Customer] into the old
/// `CustomerSummary` shape for that screen has been removed; the screen now
/// fetches its own data by id.
class CustomerSearchTab extends StatefulWidget {
  const CustomerSearchTab({
    super.key,
    this.controller,
    this.user,
    this.autofocus = false,
  });

  /// Focus the search box on open.
  final bool autofocus;

  /// Injectable for tests; defaults to a fresh
  /// `CustomerListController()` (real repository) in production, matching
  /// how the other list screens are constructed at their call sites.
  final CustomerListController? controller;

  /// Injectable for tests, matching `CustomerDetailScreen`. In production it
  /// is null and the gate reads `Authenticator.user`.
  final User? user;

  @override
  State<CustomerSearchTab> createState() => _CustomerSearchTabState();
}

class _CustomerSearchTabState extends State<CustomerSearchTab> {
  final _ctrl = TextEditingController();
  late final CustomerListController _controller;
  late final bool _ownsController;

  User? get _user => widget.user ?? Authenticator.user;

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? CustomerListController();
    _ownsController = widget.controller == null;
    unawaited(_controller.loadCustomers());
  }

  @override
  void dispose() {
    if (_ownsController) _controller.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  /// The search text prefills the new customer's name or phone; the new
  /// customer's page opens once saved.
  Future<void> _createCustomer() async {
    final created = await showNewCustomerSheet(
      context,
      initialQuery: _ctrl.text,
    );
    if (created == null || !mounted) return;
    unawaited(_controller.refresh());
    await AppNav.to(CustomerDetailScreen(customerId: created.id));
  }

  @override
  Widget build(BuildContext context) {
    // P3-X1: the surface itself is gated, not just its actions. The server
    // is authoritative (`customers.view` → 403), but a staff member without
    // the permission should meet an explanation, not an empty list that
    // looks like missing data.
    if (!canSeeView(_user, 'customers.view')) {
      return const EmptyState(
        message: 'Танд үйлчлүүлэгчийн жагсаалт харах эрх байхгүй байна.',
        icon: Icons.lock_outline,
      );
    }
    return ChangeNotifierProvider<CustomerListController>.value(
      value: _controller,
      child: Consumer<CustomerListController>(
        builder: (context, ctrl, _) {
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppDimens.paddingMD,
                  AppDimens.paddingMD,
                  AppDimens.paddingMD,
                  0,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: ListSearchBar(
                        controller: _ctrl,
                        hintText: 'Нэр, утас, регистрээр хайх',
                        autofocus: widget.autofocus,
                        onChanged: ctrl.setQuery,
                        onClear: () {
                          _ctrl.clear();
                          ctrl.setQuery('');
                        },
                        loading: ctrl.listState is AsyncLoading,
                        padding: EdgeInsets.zero,
                      ),
                    ),
                    // Entry point for the P3-F7 broadcast surface — an
                    // imperative push (not a route: `lib/app/router.dart` is
                    // owned by the concurrent P3-F6 worker this cycle).
                    // Gated on the same permission the screen itself
                    // re-checks. The screen's own check is authoritative and
                    // the server is authoritative over both — this only stops
                    // staff without `customers.notify` being shown a control
                    // that leads to a refusal. Uses the `user ?? Authenticator`
                    // pattern the detail screens use, so tests inject a user
                    // rather than needing a live Hive box.
                    PermissionGate(
                      permission: 'customers.notify',
                      user: _user,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 8),
                        // Same outlined square as ListSearchBar's filter
                        // button on the Orders/Appointments lists.
                        child: IconButton.outlined(
                          icon: const Icon(Icons.campaign_outlined),
                          tooltip: 'Зар мэдээ илгээх',
                          color: context.colors.textPrimary,
                          style: IconButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            side: BorderSide(color: context.colors.divider),
                          ),
                          onPressed: () =>
                              AppNav.to(const CustomerBroadcastScreen()),
                        ),
                      ),
                    ),
                    // Register a customer straight from the list (before, only
                    // inside the order / appointment / vehicle forms).
                    PermissionGate(
                      permission: 'customers.create',
                      user: _user,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: IconButton.filled(
                          key: const ValueKey('customer_list_create'),
                          icon: const Icon(Icons.person_add_alt_1_outlined),
                          tooltip: 'Шинэ үйлчлүүлэгч',
                          style: IconButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: _createCustomer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(
                    AppDimens.paddingMD,
                    AppDimens.paddingXS,
                    AppDimens.paddingMD,
                    AppDimens.paddingXS,
                  ),
                  child: Row(
                    children: [
                      FilterPill(
                        label: 'Бүгд',
                        selected: ctrl.kind == null,
                        onTap: () => ctrl.setKind(null),
                      ),
                      const SizedBox(width: 8),
                      FilterPill(
                        label: 'Байгууллага',
                        selected: ctrl.kind == CustomerKindFilter.org,
                        onTap: () => ctrl.setKind(CustomerKindFilter.org),
                      ),
                      const SizedBox(width: 8),
                      FilterPill(
                        label: 'Хувь хүн',
                        selected: ctrl.kind == CustomerKindFilter.person,
                        onTap: () => ctrl.setKind(CustomerKindFilter.person),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: AsyncStateView<List<Customer>>(
                  state: ctrl.listState,
                  isEmpty: (value) => value.isEmpty,
                  empty: EmptyState(
                    message: ctrl.query.isEmpty
                        ? 'Үйлчлүүлэгч алга'
                        : 'Үйлчлүүлэгч олдсонгүй',
                    icon: Icons.person_search_outlined,
                  ),
                  onRetry: ctrl.refresh,
                  builder: (context, customers) => RefreshIndicator(
                    onRefresh: ctrl.refresh,
                    child: ListView.separated(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(
                        AppDimens.paddingMD,
                        AppDimens.paddingSM,
                        AppDimens.paddingMD,
                        AppDimens.paddingMD,
                      ),
                      itemCount: customers.length + 1,
                      separatorBuilder: (context, i) =>
                          const SizedBox(height: AppDimens.paddingSM),
                      itemBuilder: (_, i) {
                        if (i == customers.length) {
                          return CustomerListFooter(
                            loadingMore: ctrl.loadingMore,
                            loadMoreError: ctrl.loadMoreError?.display,
                            hasNext: ctrl.hasNext,
                            total: ctrl.total,
                            onLoadMore: () => unawaited(ctrl.loadMore()),
                          );
                        }
                        final c = customers[i];
                        return CustomerCard(
                          customer: c,
                          onTap: () =>
                              AppNav.to(CustomerDetailScreen(customerId: c.id)),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
