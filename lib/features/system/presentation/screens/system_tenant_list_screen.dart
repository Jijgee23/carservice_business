import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:carservice_business/app/theme/app_theme.dart';
import 'package:carservice_business/core/domain/system_session.dart';
import 'package:carservice_business/core/utils/result.dart';
import 'package:carservice_business/core/widgets/adaptive/async_state_view.dart';
import 'package:carservice_business/core/widgets/common/ops_kit.dart';
import 'package:carservice_business/core/widgets/dialogs/confirm_sheet.dart';
import 'package:carservice_business/core/widgets/filter_pill.dart';
import 'package:carservice_business/core/widgets/list_search_bar.dart';
import 'package:carservice_business/core/widgets/mixin/pagination_mixin.dart';
import 'package:carservice_business/core/widgets/mixin/search_debounce_mixin.dart';
import 'package:carservice_business/features/auth/presentation/controllers/auth_controller.dart';
import 'package:carservice_business/features/system/domain/system_models.dart';
import 'package:carservice_business/features/system/domain/system_repository.dart';
import 'package:carservice_business/features/system/presentation/controllers/system_tenant_list_controller.dart';
import 'package:carservice_business/features/system/presentation/screens/system_password_screen.dart';
import 'package:carservice_business/features/system/presentation/screens/system_tenant_detail_screen.dart';
import 'package:carservice_business/features/system/presentation/screens/system_tenant_form_screen.dart';

/// Home of the system realm — «Харилцагчид»: every tenant (workshop) with
/// search, active / suspended filter, the owner's activation state, and
/// registration (`tenants.create`). Detail, edit, suspend and the account
/// sheet (permissions, password, sign-out) hang off it.
class SystemTenantListScreen extends StatelessWidget {
  const SystemTenantListScreen({super.key, this.repository, this.admin});

  final SystemRepository? repository;

  /// Defaults to the signed-in system admin.
  final SystemAdmin? admin;

  @override
  Widget build(BuildContext context) => ChangeNotifierProvider(
    create: (_) => SystemTenantListController(repo: repository)..load(),
    child: _Body(admin: admin),
  );
}

AuthController? _maybeAuth(BuildContext context) {
  try {
    return context.read<AuthController>();
  } on ProviderNotFoundException {
    return null;
  }
}

class _Body extends StatefulWidget {
  const _Body({required this.admin});

  final SystemAdmin? admin;

  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> with SearchDebounceMixin, PaginationMixin {
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    initPagination(() => context.read<SystemTenantListController>().loadMore());
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshAdmin());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Permissions are re-read on every server call; the app re-reads them on
  /// open so the buttons it shows match (a failure keeps the stored ones).
  Future<void> _refreshAdmin() async {
    if (!mounted) return;
    final repo = context.read<SystemTenantListController>().repository;
    final auth = _maybeAuth(context);
    final result = await repo.me();
    if (result case Ok(:final value)) auth?.updateSystemAdmin(value);
  }

  SystemAdmin? get _admin => widget.admin ?? _maybeAuth(context)?.systemSession?.admin;

  Future<void> _openDetail(SystemTenantSummary tenant) async {
    final controller = context.read<SystemTenantListController>();
    final changed = await Navigator.of(context).push<SystemTenantDetail>(
      MaterialPageRoute(
        builder: (_) => SystemTenantDetailScreen(tenantId: tenant.id, repository: controller.repository, admin: _admin),
      ),
    );
    if (changed != null) controller.applyDetail(changed);
  }

  Future<void> _register() async {
    final controller = context.read<SystemTenantListController>();
    final registered = await Navigator.of(context).push<SystemTenantRegistered>(
      MaterialPageRoute(builder: (_) => SystemTenantFormScreen(repository: controller.repository)),
    );
    if (registered == null || !mounted) return;
    await controller.load();
    if (!mounted) return;
    await Navigator.of(context).push<SystemTenantDetail>(
      MaterialPageRoute(
        builder: (_) => SystemTenantDetailScreen(
          tenantId: registered.tenant.id,
          repository: controller.repository,
          admin: _admin,
        ),
      ),
    );
    if (mounted) await controller.load();
  }

  Future<void> _openAccount() async {
    final admin = _admin;
    if (admin == null) return;
    final repo = context.read<SystemTenantListController>().repository;
    final auth = _maybeAuth(context);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _AccountSheet(
        admin: admin,
        onPassword: () {
          Navigator.of(sheetContext).pop();
          Navigator.of(context).push<bool>(
            MaterialPageRoute(builder: (_) => SystemPasswordScreen(repository: repo)),
          );
        },
        onLogout: () async {
          final ok = await ConfirmSheet.show(
            sheetContext,
            title: 'Гарах уу?',
            message: 'Та системээс гарахдаа итгэлтэй байна уу?',
            confirmLabel: 'Гарах',
            icon: Icons.logout_rounded,
            isDangerous: true,
          );
          if (!ok) return;
          if (sheetContext.mounted) Navigator.of(sheetContext).pop();
          await auth?.logout();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<SystemTenantListController>();
    final admin = _admin;
    final canCreate = admin?.can(SystemPermission.tenantsCreate) ?? false;
    return Scaffold(
      backgroundColor: context.colors.background,
      appBar: AppBar(
        title: const Text('Харилцагчид'),
        actions: [
          IconButton(tooltip: 'Шинэчлэх', icon: const Icon(Icons.refresh_rounded), onPressed: c.load),
          IconButton(
            key: const ValueKey('system_account'),
            tooltip: 'Миний бүртгэл',
            icon: const Icon(Icons.account_circle_outlined),
            onPressed: _openAccount,
          ),
        ],
      ),
      floatingActionButton: canCreate
          ? FloatingActionButton.extended(
              key: const ValueKey('system_tenant_create'),
              onPressed: _register,
              icon: const Icon(Icons.add_business_rounded),
              label: const Text('Харилцагч бүртгэх'),
            )
          : null,
      body: Column(
        children: [
          ListSearchBar(
            controller: _search,
            hintText: 'Нэр, регистр, имэйл, утас',
            onChanged: (v) => onSearchChanged(v, c.setQuery),
            onClear: () {
              _search.clear();
              c.setQuery('');
            },
          ),
          _StatusFilters(controller: c),
          Expanded(
            child: AsyncStateView<List<SystemTenantSummary>>(
              state: c.state,
              onRetry: c.load,
              isEmpty: (rows) => rows.isEmpty,
              empty: _Empty(filtered: c.query.isNotEmpty || c.status != null, canCreate: canCreate, onCreate: _register),
              builder: (context, rows) => RefreshIndicator(
                onRefresh: c.load,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final gutter = ((constraints.maxWidth - 720) / 2).clamp(16.0, double.infinity);
                    return ListView.separated(
                      controller: scrollController,
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(gutter, 4, gutter, 96),
                      itemCount: rows.length + 1,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, i) {
                        if (i == rows.length) return _ListFooter(controller: c, shown: rows.length);
                        return _TenantCard(tenant: rows[i], onTap: () => _openDetail(rows[i]));
                      },
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusFilters extends StatelessWidget {
  const _StatusFilters({required this.controller});

  final SystemTenantListController controller;

  @override
  Widget build(BuildContext context) {
    final t = CarserviceTheme.of(context);
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          FilterPill(
            key: const ValueKey('system_filter_all'),
            label: 'Бүгд',
            selected: controller.status == null,
            onTap: () => controller.setStatus(null),
          ),
          const SizedBox(width: 8),
          FilterPill(
            key: const ValueKey('system_filter_active'),
            label: 'Идэвхтэй',
            selected: controller.status == SystemTenantStatus.active,
            color: t.ok,
            onTap: () => controller.setStatus(SystemTenantStatus.active),
          ),
          const SizedBox(width: 8),
          FilterPill(
            key: const ValueKey('system_filter_suspended'),
            label: 'Түр хаасан',
            selected: controller.status == SystemTenantStatus.suspended,
            color: t.warn,
            onTap: () => controller.setStatus(SystemTenantStatus.suspended),
          ),
        ],
      ),
    );
  }
}

class _TenantCard extends StatelessWidget {
  const _TenantCard({required this.tenant, required this.onTap});

  final SystemTenantSummary tenant;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = CarserviceTheme.of(context);
    final owner = tenant.owner;
    return OpsCard(
      key: ValueKey('system_tenant_${tenant.id}'),
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: tenant.suspended ? OpsTone.warn.background(t) : t.shellBackground,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              tenant.suspended ? Icons.pause_circle_outline_rounded : Icons.storefront_outlined,
              size: 20,
              color: tenant.suspended ? t.warn : t.ink,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tenant.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: t.ink),
                ),
                const SizedBox(height: 2),
                Text(
                  [tenant.registerNumber, tenant.phone1].where((s) => s.isNotEmpty).join(' · '),
                  style: opsMono(context, fontSize: 12),
                ),
                if (owner != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    'Эзэн: ${owner.fullName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: t.mutedText),
                  ),
                ],
                if (tenant.suspended || tenant.ownerPending || tenant.isTest) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (tenant.suspended) const OpsPill('Түр хаасан', tone: OpsTone.warn),
                      if (tenant.ownerPending) const OpsPill('Эзэн идэвхжээгүй', tone: OpsTone.info),
                      if (tenant.isTest) const OpsPill('Тест'),
                    ],
                  ),
                ],
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: t.mutedText3),
        ],
      ),
    );
  }
}

class _ListFooter extends StatelessWidget {
  const _ListFooter({required this.controller, required this.shown});

  final SystemTenantListController controller;
  final int shown;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (controller.loadingMore) {
      return const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator()));
    }
    final err = controller.loadMoreError;
    if (err != null) {
      return Center(
        child: TextButton.icon(
          onPressed: controller.loadMore,
          icon: const Icon(Icons.refresh_rounded),
          label: Text('${err.display} — дахин оролдох'),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        controller.hasNext ? 'Доош гүйлгэвэл үргэлжилнэ' : 'Нийт ${controller.total} харилцагч',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 12, color: c.textHint),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.filtered, required this.canCreate, required this.onCreate});

  final bool filtered;
  final bool canCreate;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.storefront_outlined, size: 48, color: context.colors.textHint),
          const SizedBox(height: 12),
          Text(filtered ? 'Хайлтад тохирох харилцагч олдсонгүй' : 'Харилцагч бүртгэгдээгүй байна'),
          if (!filtered && canCreate) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: onCreate,
              icon: const Icon(Icons.add_business_rounded),
              label: const Text('Харилцагч бүртгэх'),
            ),
          ],
        ],
      ),
    ),
  );
}

class _AccountSheet extends StatelessWidget {
  const _AccountSheet({required this.admin, required this.onPassword, required this.onLogout});

  final SystemAdmin admin;
  final VoidCallback onPassword;
  final Future<void> Function() onLogout;

  static const _labels = {
    SystemPermission.tenantsView: 'Харилцагч харах',
    SystemPermission.tenantsCreate: 'Харилцагч бүртгэх',
    SystemPermission.tenantsEdit: 'Мэдээлэл засах',
    SystemPermission.tenantsSuspend: 'Түр хаах / нээх',
  };

  @override
  Widget build(BuildContext context) {
    final t = CarserviceTheme.of(context);
    return SafeArea(
      child: Container(
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: t.panel, borderRadius: BorderRadius.circular(20)),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  OpsAvatar(initials: opsInitials(admin.firstName, admin.lastName)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          admin.fullName,
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: t.ink),
                        ),
                        Text(admin.email, style: TextStyle(fontSize: 13, color: t.mutedText)),
                      ],
                    ),
                  ),
                  OpsPill(admin.isRoot ? 'Админ' : 'System ажилтан', tone: OpsTone.accent),
                ],
              ),
              const SizedBox(height: 16),
              const OpsSectionLabel('Миний эрх'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final p in admin.permissions) OpsPill(_labels[p] ?? p, icon: Icons.check_rounded),
                  if (admin.permissions.isEmpty) const OpsPill('Эрх олгогдоогүй'),
                ],
              ),
              const SizedBox(height: 16),
              OpsGroup(
                children: [
                  OpsGroupRow(
                    key: const ValueKey('system_change_password'),
                    icon: Icons.lock_outline_rounded,
                    title: 'Нууц үг солих',
                    onTap: onPassword,
                  ),
                  OpsGroupRow(
                    key: const ValueKey('system_logout'),
                    icon: Icons.logout_rounded,
                    title: 'Гарах',
                    tone: OpsTone.accent,
                    titleColor: t.danger,
                    onTap: onLogout,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
