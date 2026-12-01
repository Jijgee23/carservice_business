import 'package:flutter/material.dart';
import 'package:carservice_business/core/utils/vehicle_plate.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'package:carservice_business/app/router.dart';
import 'package:carservice_business/app/theme/app_theme.dart';
import 'package:carservice_business/core/domain/subscription.dart';
import 'package:carservice_business/core/domain/user.dart';
import 'package:carservice_business/core/utils/result.dart';
import 'package:carservice_business/core/widgets/dialogs/confirm_sheet.dart';
import 'package:carservice_business/features/diagnostics/presentation/screens/report_detail_screen.dart';
import 'package:carservice_business/features/orders/data/order_settings_service.dart';
import 'package:carservice_business/features/orders/domain/postpaid_settlement.dart';
import 'package:carservice_business/features/orders/presentation/screens/order_payment_screen.dart';
import 'package:carservice_business/features/orders/presentation/widgets/detail/order_item_widgets.dart';
import 'package:carservice_business/features/orders/presentation/widgets/diagnostic_template_picker_sheet.dart';
import 'package:carservice_business/features/today/presentation/widgets/today_order_actions_sheet.dart';
import 'package:carservice_business/core/services/auth_storage.dart';
import 'package:carservice_business/core/services/subscription_service.dart';
import 'package:carservice_business/core/utils/async_value.dart';
import 'package:carservice_business/core/widgets/adaptive/breakpoints.dart';
import 'package:carservice_business/core/widgets/dialogs/message.dart';
import 'package:carservice_business/features/orders/domain/order.dart';
import 'package:carservice_business/features/orders/domain/orders_repository.dart';
import 'package:carservice_business/features/orders/presentation/feature_theme.dart';
import 'package:carservice_business/features/orders/presentation/screens/create_order_screen.dart';
import 'package:carservice_business/features/orders/presentation/widgets/order_status_prompt.dart';
import 'package:carservice_business/features/overview/presentation/screens/home_screen.dart';
import 'package:carservice_business/features/profile/presentation/screens/profile_screen.dart';
import 'package:carservice_business/features/appointments/domain/appointment.dart';
import 'package:carservice_business/features/today/presentation/controllers/today_appointments_controller.dart';
import 'package:carservice_business/features/today/presentation/controllers/today_orders_controller.dart';
import 'package:carservice_business/features/today/presentation/widgets/today_appointments_timeline.dart';
import 'package:carservice_business/features/today/presentation/widgets/today_order_card.dart';
import 'package:carservice_business/core/navigation/app_nav.dart';
import 'package:carservice_business/core/widgets/adaptive/permission_gate.dart';
import 'package:carservice_business/core/widgets/common/ops_kit.dart';
import 'package:carservice_business/features/diagnostics/presentation/controllers/new_inspection_controller.dart';
import 'package:carservice_business/features/diagnostics/presentation/screens/new_inspection_screen.dart';
import 'package:carservice_business/features/shell/presentation/controllers/working_branch_controller.dart';
import 'package:carservice_business/features/today/presentation/widgets/today_home_widgets.dart';

/// The work-first home (tenant-app design "Нүүр"): quick actions, then
/// today's orders, each card carrying its order's next step (start, finish
/// the work, take payment, complete) and a ⋯ sheet with the rest
/// (diagnostics, reports, payment). Tablets (≥840dp) show the three lanes
/// side by side; narrower screens one list — in progress, waiting, done —
/// each card showing its status.
class TodayScreen extends StatefulWidget {
  const TodayScreen({
    super.key,
    this.controller,
    this.appointmentsController,
    this.user,
    this.loadSubscription,
    this.sessionOpenLookup,
  });

  /// Test seam. When null the screen owns a controller built on the app's
  /// [OrdersRepository]. The Orders tab's shared list controller is never
  /// used here, so the Today board cannot overwrite its filters.
  final TodayOrdersController? controller;

  /// Test seam for the appointments timeline. When null the screen owns a
  /// controller built on the default [AppointmentsRepository], mirroring
  /// [controller].
  final TodayAppointmentsController? appointmentsController;
  final User? user;

  /// Test seam; defaults to [SubscriptionService.getStatus].
  final Future<SubscriptionStatus?> Function()? loadSubscription;

  /// Test seam for the payment screen's cash-drawer flag; defaults to the
  /// cash API.
  final Future<Result<bool>> Function(String branchId)? sessionOpenLookup;

  @override
  State<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends State<TodayScreen> {
  late final TodayOrdersController _controller =
      widget.controller ??
      TodayOrdersController(repository: context.read<OrdersRepository>());
  late final TodayAppointmentsController _apptController =
      widget.appointmentsController ?? TodayAppointmentsController();
  SubscriptionStatus? _sub;
  bool _apptSectionExpanded = false;
  bool _apptStarted = false;

  User? get _user => widget.user ?? Authenticator.user;

  bool _has(String permission) =>
      _user?.isOwner == true ||
      _user?.role?.permissions.contains(permission) == true;

  bool get _canCreate => _has('orders.create');
  bool get _canViewPayments => _has('payments.view');
  bool get _canViewAppointments => _has('appointments.view');
  bool get _canEditAppointments => _has('appointments.edit');
  bool get _canItemStatus => _has('orders.itemStatus');
  bool get _canFillDiagnostics => _has('diagnostics.create');
  bool get _canViewReports => _has('diagnostics.view');

  bool _canEdit(ServiceOrderSummary order) =>
      _has('orders.edit') ||
      (_user?.role?.permissions.contains('orders.editOwn') == true &&
          order.assignedTo?.id == _user?.id);

  @override
  void initState() {
    super.initState();
    _controller.start();
    // Хаах дүрэм (төлбөр дутуу хаах) — карт дээрх дараагийн алхмыг тооцоход.
    OrderSettingsService.instance.get().then((_) {
      if (mounted) setState(() {});
    });
    (widget.loadSubscription ?? SubscriptionService.instance.getStatus)().then((
      sub,
    ) {
      if (mounted) setState(() => _sub = sub);
    });
  }

  // ─── Working branch ───────────────────────────────────────────────────────
  // Switching branch (Меню → Солих) reloads the board at once instead of
  // showing the old branch until the next minute's poll.

  WorkingBranchController? _branch;
  String? _branchSelection;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    WorkingBranchController? next;
    try {
      next = context.read<WorkingBranchController>();
    } on ProviderNotFoundException {
      next = null; // tests and embeds without the shell
    }
    if (identical(next, _branch)) return;
    _branch?.removeListener(_onBranchChanged);
    _branch = next;
    _branchSelection = next?.selection;
    next?.addListener(_onBranchChanged);
  }

  void _onBranchChanged() {
    final selection = _branch?.selection;
    if (!mounted) return;
    setState(() {}); // the branch line under the title
    if (selection == _branchSelection) return;
    _branchSelection = selection;
    _controller.load();
    if (_apptStarted) _apptController.load();
  }

  /// «Салбар: …» under the title — only for users with several branches.
  String? get _branchLabel {
    final branch = _branch;
    if (branch == null || branch.options.branches.length < 2) return null;
    if (branch.isAllBranches) return 'Бүх салбар';
    final id = branch.selectedBranchId;
    for (final b in branch.options.branches) {
      if (b.id == id) return b.name;
    }
    return null;
  }

  @override
  void dispose() {
    _branch?.removeListener(_onBranchChanged);
    if (widget.controller == null) _controller.dispose();
    if (widget.appointmentsController == null) _apptController.dispose();
    super.dispose();
  }

  /// The card's next step. An in-progress order finishes its work first,
  /// then takes payment, then completes: the order the server checks
  /// before «Дуусгах» (`ITEMS_NOT_COMPLETED`, `PAYMENT_INCOMPLETE`).
  TodayCardAction? _actionFor(ServiceOrderSummary order) {
    switch (order.status) {
      case OrderStatus.SCHEDULED:
        return _canEdit(order) ? TodayCardAction.start : null;
      case OrderStatus.IN_PROGRESS:
        if ((order.unfinishedWorkCount ?? 0) > 0 &&
            _canEdit(order) &&
            _canItemStatus) {
          return TodayCardAction.finishWork;
        }
        if (_unpaidBlocksCompletion(order) && _canViewPayments) {
          return TodayCardAction.pay;
        }
        return _canEdit(order) ? TodayCardAction.complete : null;
      case OrderStatus.COMPLETED:
        return _canViewPayments && order.paymentStatus != PaymentStatus.PAID
            ? TodayCardAction.pay
            : null;
      case OrderStatus.CANCELLED:
        return null;
    }
  }

  /// The balance stops «Дуусгах» (see [ServiceOrderSummary.completionBlocker]).
  /// With the tenant's `allowCloseUnpaid`, a regular order closes like a
  /// postpaid one: only for users who may settle later.
  bool _unpaidBlocksCompletion(ServiceOrderSummary order) {
    final balance = order.unpaidBalance;
    if (order.isInternal || balance == null || balance <= 0.004) return false;
    final unpaidClosable =
        order.isPostpaid || OrderSettingsService.instance.current.allowCloseUnpaid;
    return !unpaidClosable || !userCanSettlePostpaid(_user);
  }

  /// Whether the card's ⋯ sheet has anything beyond opening the detail.
  bool _hasMore(ServiceOrderSummary order) =>
      order.status == OrderStatus.IN_PROGRESS ||
      (order.status != OrderStatus.CANCELLED &&
          _canViewPayments &&
          !order.isInternal &&
          order.paymentStatus != PaymentStatus.PAID);

  /// Full-screen, above the bottom navigation, like the Orders list cards.
  Future<void> _open(ServiceOrderSummary order) async {
    await AppNav.toNamed<void>(AppPages.orderDetail, arguments: order.id);
    if (mounted) await _controller.load();
  }

  /// Appointments show on tablets only (a column or a collapsible section);
  /// phones have the Цаг tab. Their controller starts — and starts polling —
  /// the first time a layout shows them.
  void _ensureAppointments() {
    if (_apptStarted) return;
    _apptStarted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _apptController.start();
    });
  }

  Widget _appointmentsPane() => TodayAppointmentsTimeline(
    controller: _apptController,
    canEditAppointments: _canEditAppointments,
    canCreateOrders: _canCreate,
    onOrderCreated: _open,
  );

  Future<void> _runAction(
    ServiceOrderSummary order,
    TodayCardAction action,
  ) async {
    switch (action) {
      case TodayCardAction.pay:
        return _pay(order);
      case TodayCardAction.finishWork:
        return _finishWork(order);
      case TodayCardAction.start:
      case TodayCardAction.complete:
        break;
    }
    final status = action == TodayCardAction.start
        ? OrderStatus.IN_PROGRESS
        : OrderStatus.COMPLETED;
    final decision = await promptOrderStatusChange(
      context,
      status,
      order: order,
    );
    if (decision == null || !mounted) return;
    final error = await _controller.changeStatus(
      order,
      status,
      durationMinutes: decision.durationMinutes,
    );
    if (!mounted) return;
    if (error != null) {
      messageError(error.display);
    } else if (status == OrderStatus.IN_PROGRESS) {
      messageComplete(
        '${plateLabel(order.vehicle.plate, order.vehicle.vin)} ажил эхэллээ',
      );
      // A started order is worked from its detail; back returns to Today.
      await _open(order);
    } else {
      messageComplete(
        '${plateLabel(order.vehicle.plate, order.vehicle.vin)} дууслаа',
      );
    }
  }

  /// Opens the order's ⋯ sheet and runs what was picked.
  Future<void> _openMenu(ServiceOrderSummary order) async {
    final choice = await AppNav.sheet<TodayMenuChoice>(
      TodayOrderActionsSheet(
        order: order,
        access: TodayMenuAccess(
          lines: _canEdit(order) && _canItemStatus,
          diagnostics: _canEdit(order) && _canFillDiagnostics,
          reports: _canViewReports,
          payments: _canViewPayments,
          complete: _canEdit(order),
        ),
        load: () => _controller.repository.getOrderDetail(order.id),
      ),
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case TodayFinishWork(:final detail):
        await _finishWork(order, detail: detail);
      case TodayFillDiagnostic(:final detail, :final item):
        await _fillDiagnostic(detail, item);
      case TodayViewReport(:final item):
        await AppNav.to<void>(
          ReportDetailScreen(
            reportId: item.diagnosticReportId!,
            deleteLocked: isLineCompletedLocked(item),
          ),
        );
        if (mounted) await _controller.load();
      case TodayPay():
        await _pay(order);
      case TodayCompleteOrder():
        await _runAction(order, TodayCardAction.complete);
      case TodayOpenDetail():
        await _open(order);
    }
  }

  /// The payment screen with «Төлбөр бүртгэх» already open.
  Future<void> _pay(ServiceOrderSummary order) async {
    await OrderPaymentScreen.open(
      context,
      orderId: order.id,
      user: widget.user,
      openRecord: true,
      repo: _controller.repository,
      sessionOpenLookup: widget.sessionOpenLookup,
    );
    if (mounted) await _controller.load();
  }

  /// Completes the order's open work lines. Diagnostics still waiting for
  /// their report are left out; when only those remain, offers to fill one.
  Future<void> _finishWork(
    ServiceOrderSummary order, {
    ServiceOrderDetail? detail,
  }) async {
    final loaded = detail ?? await _loadDetail(order);
    if (loaded == null || !mounted) return;
    final lines = completableLines(loaded.items);
    final pending = reportPendingLines(loaded.items);
    final plate = plateLabel(order.vehicle.plate, order.vehicle.vin);
    if (lines.isEmpty) {
      if (pending.isNotEmpty && _canFillDiagnostics) {
        final fill = await ConfirmSheet.show(
          context,
          title: 'Оношилгоо бөглөх шаардлагатай',
          message:
              '«${pending.first.description}» оношилгооны тайланг бөглөсний '
              'дараа ажил дуусна.',
          confirmLabel: 'Бөглөх',
          icon: Icons.fact_check_outlined,
          iconColor: context.opsAccent,
        );
        if (fill && mounted) await _fillDiagnostic(loaded, pending.first);
      } else {
        messageComplete('$plate · дуусгах ажил үлдээгүй');
        await _controller.load();
      }
      return;
    }
    final ok = await ConfirmSheet.show(
      context,
      title: 'Бүх ажлыг дуусгах уу?',
      message: [
        '${lines.length} ажлын мөрийг "Дууссан" болгоно.',
        if (pending.isNotEmpty)
          '${pending.length} оношилгооны мөр тайлангүй тул алгасна.',
      ].join('\n'),
      confirmLabel: 'Дуусгах',
      icon: Icons.done_all_rounded,
      iconColor: context.opsGood,
    );
    if (!ok || !mounted) return;
    final result = await _controller.completeLines(order, [
      for (final line in lines) line.id,
    ]);
    if (!mounted) return;
    if (result.firstError case final error?) {
      messageError(
        result.done > 0
            ? '${result.done}/${lines.length} мөр дууссан. ${error.display}'
            : error.display,
      );
    } else {
      messageComplete('$plate · ${result.done} ажил дууслаа');
    }
  }

  Future<ServiceOrderDetail?> _loadDetail(ServiceOrderSummary order) async {
    final result = await _controller.detail(order.id);
    switch (result) {
      case Ok(:final value):
        return value;
      case Err(:final error):
        if (mounted) messageError(error.display);
        return null;
    }
  }

  /// The diagnostic form for [item]; the board reloads after it.
  Future<void> _fillDiagnostic(
    ServiceOrderDetail detail,
    ServiceItem item,
  ) async {
    await openOrderDiagnostic(
      context,
      orderId: detail.id,
      item: item,
      vehicle: detail.vehicle,
      customer: detail.customer,
    );
    if (mounted) await _controller.load();
  }

  Future<void> _create() async {
    final created = await AppNav.to<ServiceOrderSummary>(
      CreateOrderScreen(repository: context.read<OrdersRepository>()),
    );
    if (created != null && mounted) await _open(created);
  }

  void _newInspection() => AppNav.to<void>(
    ChangeNotifierProvider(
      create: (_) => NewInspectionController(),
      child: const NewInspectionScreen(),
    ),
  );

  /// Existing features only, each behind the permission its screen needs.
  /// (The design's plate scanner has no counterpart in the app; search by
  /// plate takes its place.)
  List<HomeQuickAction> get _quickActions => [
    if (_canCreate)
      HomeQuickAction(
        key: const ValueKey('today_create_order'),
        icon: Icons.add_rounded,
        label: 'Хүлээн авах',
        onTap: _create,
      ),
    // Hidden once the plan is known to lack diagnostics (403 MODULE_DISABLED).
    if (_canFillDiagnostics &&
        (_sub?.allowsModule('enable_diagnostics') ?? true))
      HomeQuickAction(
        key: const ValueKey('today_new_inspection'),
        icon: Icons.fact_check_outlined,
        label: 'Оношилгоо',
        onTap: _newInspection,
      ),
    if (canSeeView(_user, 'customers') || canSeeView(_user, 'vehicles'))
      HomeQuickAction(
        key: const ValueKey('today_search'),
        icon: Icons.manage_search_rounded,
        label: 'Дугаар хайх',
        // Plate search: open on the vehicle tab when the user may see it.
        onTap: () => AppNav.push<void>(
          canSeeView(_user, 'vehicles')
              ? '${AppRoutes.search}?tab=vehicles'
              : AppRoutes.search,
        ),
      ),
    if (canSeeView(_user, 'services'))
      HomeQuickAction(
        key: const ValueKey('today_goods'),
        icon: Icons.inventory_2_outlined,
        label: 'Сэлбэг',
        onTap: () => AppNav.push<void>('${AppRoutes.services}?type=goods'),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) => LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final wide = width >= AdaptiveBreakpoints.expanded;
          final tier = AdaptiveBreakpoints.ofWidth(width);
          // Tablet landscape: appointments get their own column beside the
          // lanes. Narrower tablets show a collapsible section inline
          // above the board instead (see `showAppointmentsInline` below).
          final showAppointmentsColumn =
              width >= AdaptiveBreakpoints.extendedRail && _canViewAppointments;
          final showAppointmentsInline =
              _canViewAppointments && !showAppointmentsColumn;
          const listFlexValue = 5;
          const detailFlexValue = 3;
          // The board's own column is narrower than the screen once the
          // appointments column takes its share — mirror that math to find
          // out how much room the board actually has.
          final boardWidth = showAppointmentsColumn
              ? width * listFlexValue / (listFlexValue + detailFlexValue)
              : width;
          // Full three-lane board only when it actually has room; once the
          // appointments column squeezes it below ~840dp, fall back to one
          // grouped, scrollable list instead of rendering three ~180dp
          // slivers no one can read.
          final boardWide = wide && boardWidth >= AdaptiveBreakpoints.expanded;
          if (_canViewAppointments &&
              (wide || tier == AdaptiveSize.compactTablet)) {
            _ensureAppointments();
          }
          final header = _Header(
            controller: _controller,
            quickActions: _quickActions,
            subscription: _sub,
            branchLabel: _branchLabel,
          );
          return switch (_controller.state) {
            AsyncLoading() => Column(
              children: [
                header,
                const Expanded(
                  child: Center(child: CircularProgressIndicator()),
                ),
              ],
            ),
            AsyncError(:final error) => Column(
              children: [
                header,
                Expanded(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(error.display, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          key: const ValueKey('today_retry'),
                          onPressed: _controller.load,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Дахин оролдох'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            AsyncData(:final value) => _buildBoard(
              header: header,
              value: value,
              wide: wide,
              tier: tier,
              boardWide: boardWide,
              showAppointmentsColumn: showAppointmentsColumn,
              showAppointmentsInline: showAppointmentsInline,
              listFlexValue: listFlexValue,
              detailFlexValue: detailFlexValue,
            ),
          };
        },
      ),
    );
  }

  Widget _buildBoard({
    required Widget header,
    required TodayBoard value,
    required bool wide,
    required AdaptiveSize tier,
    required bool boardWide,
    required bool showAppointmentsColumn,
    required bool showAppointmentsInline,
    required int listFlexValue,
    required int detailFlexValue,
  }) {
    final boardContent = wide
        ? (boardWide
              ? _WideBoard(
                  header: header,
                  board: value,
                  cardFor: _card,
                  appointments: showAppointmentsInline
                      ? _CollapsibleAppointments(
                          controller: _apptController,
                          expanded: _apptSectionExpanded,
                          onToggle: () => setState(
                            () => _apptSectionExpanded = !_apptSectionExpanded,
                          ),
                          child: _appointmentsPane(),
                        )
                      : null,
                )
              : _GroupedBoard(
                  header: header,
                  board: value,
                  cardFor: _card,
                  appointments: showAppointmentsInline
                      ? _CollapsibleAppointments(
                          controller: _apptController,
                          expanded: _apptSectionExpanded,
                          onToggle: () => setState(
                            () => _apptSectionExpanded = !_apptSectionExpanded,
                          ),
                          child: _appointmentsPane(),
                        )
                      : null,
                ))
        : _NarrowBoard(
            header: header,
            board: value,
            onRefresh: _controller.load,
            cardFor: _card,
            showAppointments:
                _canViewAppointments && tier == AdaptiveSize.compactTablet,
            apptExpanded: _apptSectionExpanded,
            onApptToggle: () =>
                setState(() => _apptSectionExpanded = !_apptSectionExpanded),
            appointmentsPaneBuilder: _canViewAppointments
                ? _appointmentsPane
                : null,
            appointmentsController: _apptController,
            onCreate: _canCreate ? _create : null,
          );
    if (!showAppointmentsColumn) return boardContent;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(flex: listFlexValue, child: boardContent),
        const VerticalDivider(width: 1),
        Expanded(flex: detailFlexValue, child: _appointmentsPane()),
      ],
    );
  }

  Widget _card(ServiceOrderSummary order) {
    final action = _actionFor(order);
    return TodayOrderCard(
      order: order,
      now: _controller.now(),
      onTap: () => _open(order),
      action: action,
      busy: _controller.isBusy(order.id),
      onAction: action == null ? null : () => _runAction(order, action),
      onMore: _hasMore(order) ? () => _openMenu(order) : null,
    );
  }
}

// ─── Header ──────────────────────────────────────────────────────────────────

/// Subscription warning, quick actions and the "Өнөөдрийн ажлууд" title
/// with refresh and «Бүгд».
class _Header extends StatelessWidget {
  const _Header({
    required this.controller,
    required this.quickActions,
    required this.subscription,
    this.branchLabel,
  });

  final TodayOrdersController controller;
  final List<HomeQuickAction> quickActions;
  final SubscriptionStatus? subscription;

  /// The working branch, so staff with several branches see whose board
  /// this is.
  final String? branchLabel;

  @override
  Widget build(BuildContext context) {
    // The header can render inside a column narrower than the device (e.g.
    // the grouped board's list share once a detail pane opens), so the
    // compact decision must use the space actually available here, not the
    // full-screen `MediaQuery` width.
    return LayoutBuilder(
      builder: (context, constraints) => _build(context, constraints.maxWidth),
    );
  }

  Widget _build(BuildContext context, double availableWidth) {
    final updated = controller.lastUpdated;
    final sub = subscription;
    // Large text scaling needs the same compact treatment as a narrow phone
    // — the "updated at" text no longer fits beside the title.
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 20;
    final compact = availableWidth < AdaptiveBreakpoints.compact || largeText;
    final t = CarserviceTheme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (sub != null && sub.needsAttention) ...[
            SubscriptionBanner(
              sub: sub,
              onTap: () => AppNav.to(const ProfileScreen()),
            ),
            const SizedBox(height: 12),
          ],
          if (quickActions.isNotEmpty) ...[
            // Full width on a phone; wider screens keep the tiles at their
            // own size instead of stretching them across the board.
            if (availableWidth >= 720)
              Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: 80.0 * quickActions.length,
                  child: HomeQuickActions(actions: quickActions),
                ),
              )
            else
              HomeQuickActions(actions: quickActions),
          ],
          const SizedBox(height: 16),
          HomeSectionHeader(
            title: 'Өнөөдрийн ажлууд',
            trailing: [
              if (updated != null && !compact)
                Text(
                  controller.refreshError != null
                      ? 'Шинэчилж чадсангүй'
                      : DateFormat('HH:mm').format(updated),
                  style: controller.refreshError != null
                      ? TextStyle(fontSize: 12, color: t.danger)
                      : opsMono(context),
                ),
              IconButton(
                key: const ValueKey('today_refresh'),
                tooltip: 'Шинэчлэх',
                color: t.mutedText,
                onPressed: controller.refreshing ? null : controller.load,
                icon: controller.refreshing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded, size: 20),
              ),
              HomeSeeAllButton(onPressed: () => AppNav.go(AppRoutes.orders)),
            ],
          ),
          if (branchLabel != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                children: [
                  Icon(Icons.store_outlined, size: 14, color: t.mutedText),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      'Салбар: $branchLabel',
                      key: const ValueKey('today_branch_label'),
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: t.mutedText),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ─── Layouts ─────────────────────────────────────────────────────────────────

typedef _CardBuilder = Widget Function(ServiceOrderSummary order);

class _WideBoard extends StatelessWidget {
  const _WideBoard({
    required this.header,
    required this.board,
    required this.cardFor,
    this.appointments,
  });

  final Widget header;
  final TodayBoard board;
  final _CardBuilder cardFor;

  /// Collapsible appointments section for tablet portrait/medium widths
  /// (840–1200dp). Null when appointments aren't visible here — either the
  /// user lacks permission, or the screen is wide enough to give them their
  /// own column instead (see `TodayScreen.build`'s `landscapeAppointments`).
  final Widget? appointments;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        header,
        _BoardNotes(board: board),
        if (appointments != null) appointments!,
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final lane in TodayLane.values)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: _LaneColumn(
                        lane: lane,
                        orders: board.lane(lane),
                        cardFor: cardFor,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// One vertical list of every lane, grouped under section headers with
/// counts, instead of three side-by-side columns. Used whenever the board's
/// own column is too narrow for three lanes to be usable — either because a
/// detail pane is open, or because the screen itself sits between 840 and
/// ~1200dp (`TodayScreen.build`'s `boardWide`).
class _GroupedBoard extends StatelessWidget {
  const _GroupedBoard({
    required this.header,
    required this.board,
    required this.cardFor,
    this.appointments,
  });

  final Widget header;
  final TodayBoard board;
  final _CardBuilder cardFor;
  final Widget? appointments;

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(child: header),
        SliverToBoxAdapter(child: _BoardNotes(board: board)),
        if (appointments != null) SliverToBoxAdapter(child: appointments!),
        for (final lane in TodayLane.values) ..._laneSlivers(context, lane),
        const SliverToBoxAdapter(child: SizedBox(height: 12)),
      ],
    );
  }

  List<Widget> _laneSlivers(BuildContext context, TodayLane lane) {
    final orders = board.lane(lane);
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Semantics(
            header: true,
            child: Row(
              children: [
                _LaneDot(lane: lane),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(lane.label, style: context.textStyles.bodyMedium),
                ),
                _CountBadge(count: orders.length),
              ],
            ),
          ),
        ),
      ),
      if (orders.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _EmptyLane(lane: lane),
          ),
        )
      else
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          sliver: SliverList.separated(
            itemCount: orders.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (_, i) => cardFor(orders[i]),
          ),
        ),
    ];
  }
}

/// Collapsible "Цаг захиалга" section shown on tablet widths that are too
/// narrow for a permanent appointments column (840–1200dp).
class _CollapsibleAppointments extends StatelessWidget {
  const _CollapsibleAppointments({
    required this.controller,
    required this.expanded,
    required this.onToggle,
    required this.child,
  });

  final TodayAppointmentsController controller;
  final bool expanded;
  final VoidCallback onToggle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final appointments = switch (controller.state) {
      AsyncData(:final value) =>
        value
            .where((a) => !a.status.isTerminal && a.serviceOrder == null)
            .toList(),
      _ => const [],
    };
    final now = controller.now();
    final upcoming = appointments
        .where((a) => a.requestedAt != null && !a.requestedAt!.isBefore(now))
        .firstOrNull;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: CarserviceTheme.of(context).panel,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: CarserviceTheme.of(context).border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              key: const ValueKey('today_appointments_toggle'),
              onTap: onToggle,
              borderRadius: BorderRadius.circular(16),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.event_outlined,
                      size: 18,
                      color: context.opsTextHint,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Цаг захиалга · ${appointments.length}',
                            style: context.textStyles.bodyMedium,
                          ),
                          if (!expanded && upcoming != null)
                            Text(
                              'Дараагийнх ${DateFormat('HH:mm').format(upcoming.requestedAt!)} · ${_upcomingLabel(upcoming)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.textStyles.caption,
                            ),
                        ],
                      ),
                    ),
                    Icon(
                      expanded ? Icons.expand_less : Icons.expand_more,
                      color: context.opsTextHint,
                    ),
                  ],
                ),
              ),
            ),
            if (expanded) SizedBox(height: 320, child: child),
          ],
        ),
      ),
    );
  }
}

class _LaneColumn extends StatelessWidget {
  const _LaneColumn({
    required this.lane,
    required this.orders,
    required this.cardFor,
  });

  final TodayLane lane;
  final List<ServiceOrderSummary> orders;
  final _CardBuilder cardFor;

  @override
  Widget build(BuildContext context) {
    final t = CarserviceTheme.of(context);
    // A pale panel, so the white cards still stand out inside it.
    return DecoratedBox(
      decoration: BoxDecoration(
        color: t.panel2,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: t.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
            child: Semantics(
              header: true,
              child: Row(
                children: [
                  _LaneDot(lane: lane),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      lane.label,
                      style: context.textStyles.bodyMedium,
                    ),
                  ),
                  _CountBadge(count: orders.length),
                ],
              ),
            ),
          ),
          Expanded(
            child: orders.isEmpty
                ? _EmptyLane(lane: lane)
                : ListView.separated(
                    key: PageStorageKey('today_lane_${lane.name}'),
                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
                    itemCount: orders.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (_, i) => cardFor(orders[i]),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Phones and compact tablets: one list of today's orders — in progress,
/// then waiting, then done; each card shows its status — under the header.
/// Compact tablets add the collapsible appointments; phones have the Цаг tab.
class _NarrowBoard extends StatelessWidget {
  const _NarrowBoard({
    required this.header,
    required this.board,
    required this.onRefresh,
    required this.cardFor,
    required this.showAppointments,
    required this.apptExpanded,
    required this.onApptToggle,
    required this.appointmentsPaneBuilder,
    required this.appointmentsController,
    this.onCreate,
  });

  final Widget header;
  final TodayBoard board;

  /// «Хүлээн авах» from the empty board; null without `orders.create`.
  final VoidCallback? onCreate;
  final Future<void> Function() onRefresh;
  final _CardBuilder cardFor;
  final bool showAppointments;
  final bool apptExpanded;
  final VoidCallback onApptToggle;

  /// Builds a fresh [TodayAppointmentsTimeline]; null when appointments
  /// aren't visible to this user.
  final Widget Function()? appointmentsPaneBuilder;
  final TodayAppointmentsController appointmentsController;

  @override
  Widget build(BuildContext context) {
    final orders = [...board.inProgress, ...board.waiting, ...board.completed];
    final paneBuilder = appointmentsPaneBuilder;
    // Room for the shell's floating nav (AdaptiveScaffold.floatNavOverContent).
    final navInset = MediaQuery.paddingOf(context).bottom;
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(child: header),
          SliverToBoxAdapter(child: _BoardNotes(board: board)),
          if (showAppointments && paneBuilder != null)
            SliverToBoxAdapter(
              child: _CollapsibleAppointments(
                controller: appointmentsController,
                expanded: apptExpanded,
                onToggle: onApptToggle,
                child: paneBuilder(),
              ),
            ),
          if (orders.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: EdgeInsets.only(bottom: navInset),
                child: _EmptyBoard(onCreate: onCreate),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 24 + navInset),
              sliver: SliverList.separated(
                itemCount: orders.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (_, i) => cardFor(orders[i]),
              ),
            ),
        ],
      ),
    );
  }
}

// ─── Small pieces ────────────────────────────────────────────────────────────

/// Honest caveats about what the board may not show.
class _BoardNotes extends StatelessWidget {
  const _BoardNotes({required this.board});
  final TodayBoard board;

  @override
  Widget build(BuildContext context) {
    final notes = <String>[
      if (board.laterCount > 0)
        'Дараагийн өдрүүдэд ${board.laterCount} засварын хуудас товлогдсон',
      if (board.truncated) 'Зарим засварын хуудас харагдахгүй байж магадгүй',
      if (board.completedMayBeIncomplete)
        'Дууссан засварын хуудасны жагсаалт дутуу байж магадгүй',
    ];
    if (notes.isEmpty) return const SizedBox.shrink();
    // «Бүгд» in the header opens the full list.
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 16, color: context.opsTextHint),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              notes.join(' · '),
              style: TextStyle(fontSize: 12, color: context.opsTextSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

class _LaneDot extends StatelessWidget {
  const _LaneDot({required this.lane});
  final TodayLane lane;

  @override
  Widget build(BuildContext context) {
    final status = switch (lane) {
      TodayLane.waiting => OrderStatus.SCHEDULED,
      TodayLane.inProgress => OrderStatus.IN_PROGRESS,
      TodayLane.completed => OrderStatus.COMPLETED,
    };
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(
        color: context.orderStatusColor(status),
        shape: BoxShape.circle,
      ),
    );
  }
}

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
    decoration: BoxDecoration(
      color: CarserviceTheme.of(context).panel,
      borderRadius: BorderRadius.circular(AppDimens.radiusFull),
      border: Border.all(color: CarserviceTheme.of(context).border),
    ),
    child: Text(
      '$count',
      style: opsMono(
        context,
        fontWeight: FontWeight.w500,
        color: CarserviceTheme.of(context).ink,
      ),
    ),
  );
}

class _EmptyLane extends StatelessWidget {
  const _EmptyLane({required this.lane});
  final TodayLane lane;

  @override
  Widget build(BuildContext context) {
    final text = switch (lane) {
      TodayLane.waiting => 'Хүлээгдэж буй засварын хуудас алга',
      TodayLane.inProgress => 'Одоогоор хийгдэж буй ажил алга',
      TodayLane.completed => 'Өнөөдөр дууссан засварын хуудас алга',
    };
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(color: context.opsTextHint),
        ),
      ),
    );
  }
}

class _EmptyBoard extends StatelessWidget {
  const _EmptyBoard({this.onCreate});

  /// Shows a «Хүлээн авах» button so an empty morning has a next step.
  final VoidCallback? onCreate;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Өнөөдөр засварын хуудас алга',
            key: const ValueKey('today_empty'),
            textAlign: TextAlign.center,
            style: TextStyle(color: context.opsTextHint),
          ),
          if (onCreate != null) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const ValueKey('today_empty_create'),
              onPressed: onCreate,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Хүлээн авах'),
            ),
          ],
        ],
      ),
    ),
  );
}

String _upcomingLabel(AppointmentSummary a) {
  final p = a.displayVehicle?.plate;
  if (p != null && p.isNotEmpty) return plateLabel(p);
  return a.customer?.fullName ?? 'Цаг захиалга';
}
