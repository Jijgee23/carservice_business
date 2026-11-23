import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:carservice_business/app/theme/app_theme.dart';
import 'package:carservice_business/core/domain/system_session.dart';
import 'package:carservice_business/core/errors/app_error.dart';
import 'package:carservice_business/core/utils/result.dart';
import 'package:carservice_business/core/widgets/adaptive/async_state_view.dart';
import 'package:carservice_business/core/widgets/common/ops_kit.dart';
import 'package:carservice_business/core/widgets/dialogs/confirm_sheet.dart';
import 'package:carservice_business/core/widgets/dialogs/message.dart';
import 'package:carservice_business/features/auth/presentation/controllers/auth_controller.dart';
import 'package:carservice_business/features/system/domain/system_models.dart';
import 'package:carservice_business/features/system/domain/system_repository.dart';
import 'package:carservice_business/features/system/presentation/controllers/system_tenant_detail_controller.dart';
import 'package:carservice_business/features/system/presentation/screens/system_tenant_form_screen.dart';

/// One tenant: contact, owner (with the activation-code action), main
/// branch and a short overview — nothing about money, credit or orders (the
/// server does not send it). Edit needs `tenants.edit`, suspend / reopen
/// `tenants.suspend`. Pops with the latest [SystemTenantDetail] when
/// something changed, so the list row can update in place.
class SystemTenantDetailScreen extends StatelessWidget {
  const SystemTenantDetailScreen({super.key, required this.tenantId, this.repository, this.admin});

  final String tenantId;
  final SystemRepository? repository;

  /// Defaults to the signed-in system admin.
  final SystemAdmin? admin;

  @override
  Widget build(BuildContext context) => ChangeNotifierProvider(
    create: (_) => SystemTenantDetailController(tenantId: tenantId, repo: repository)..load(),
    child: _Body(admin: admin),
  );
}

class _Body extends StatefulWidget {
  const _Body({required this.admin});

  final SystemAdmin? admin;

  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> {
  /// Set once the tenant was edited / suspended / reopened here.
  SystemTenantDetail? _changed;

  SystemAdmin? get _admin {
    if (widget.admin != null) return widget.admin;
    try {
      return context.read<AuthController>().systemSession?.admin;
    } on ProviderNotFoundException {
      return null;
    }
  }

  Future<void> _edit(SystemTenantDetail tenant) async {
    final controller = context.read<SystemTenantDetailController>();
    final updated = await Navigator.of(context).push<SystemTenantUpdated>(
      MaterialPageRoute(
        builder: (_) => SystemTenantFormScreen(repository: controller.repository, existing: tenant),
      ),
    );
    if (updated == null || !mounted) return;
    controller.adopt(updated.tenant);
    if (updated.changed) {
      _changed = updated.tenant;
      messageComplete('Хадгалагдлаа.');
    }
  }

  Future<void> _toggleSuspended(SystemTenantDetail tenant) async {
    final controller = context.read<SystemTenantDetailController>();
    final suspend = !tenant.suspended;
    final ok = await ConfirmSheet.show(
      context,
      title: suspend ? '«${tenant.name}»-г түр хаах уу?' : '«${tenant.name}»-г дахин нээх үү?',
      message: suspend
          ? 'Түр хаасан байгууллага системд нэвтэрч, ажиллах боломжгүй болно. Өгөгдөл хэвээр үлдэнэ.'
          : 'Байгууллага дахин нэвтэрч, ажиллах боломжтой болно.',
      confirmLabel: suspend ? 'Хаах' : 'Нээх',
      icon: suspend ? Icons.pause_circle_outline_rounded : Icons.play_circle_outline_rounded,
      isDangerous: suspend,
    );
    if (!ok || !mounted) return;
    final result = await (suspend ? controller.suspend() : controller.activate());
    if (!mounted) return;
    switch (result) {
      case Ok(:final value):
        _changed = value;
        messageComplete(suspend ? 'Түр хаагдлаа.' : 'Дахин нээгдлээ.');
      case Err(:final error):
        messageError(error.display);
    }
  }

  Future<void> _sendCode() async {
    final controller = context.read<SystemTenantDetailController>();
    final result = await controller.sendActivationCode();
    if (!mounted) return;
    switch (result) {
      case Ok(:final value):
        messageComplete(
          value.maskedPhone == null ? 'Идэвхжүүлэх код илгээгдлээ.' : '${value.maskedPhone} дугаарт код илгээгдлээ.',
        );
      case Err(:final error):
        // THROTTLED / ALREADY_ACTIVE / SMS_FAILED carry the server's own text.
        if (error.code == SystemErrorCodes.alreadyActive) controller.load();
        messageError(error.display);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<SystemTenantDetailController>();
    final admin = _admin;
    final tenant = c.tenant;
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        backgroundColor: context.colors.background,
        appBar: AppBar(
          title: Text(tenant?.name ?? 'Харилцагч', maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: [
            if (tenant != null && (admin?.can(SystemPermission.tenantsEdit) ?? false))
              IconButton(
                key: const ValueKey('system_tenant_edit'),
                tooltip: 'Засах',
                icon: const Icon(Icons.edit_outlined),
                onPressed: c.busy ? null : () => _edit(tenant),
              ),
          ],
        ),
        bottomNavigationBar: tenant != null && (admin?.can(SystemPermission.tenantsSuspend) ?? false)
            ? OpsBottomActionBar(
                children: [
                  Expanded(
                    child: tenant.suspended
                        ? OpsPrimaryButton(
                            key: const ValueKey('system_tenant_activate'),
                            label: 'Дахин нээх',
                            icon: Icons.play_arrow_rounded,
                            loading: c.busy,
                            onPressed: () => _toggleSuspended(tenant),
                          )
                        : OpsSecondaryButton(
                            key: const ValueKey('system_tenant_suspend'),
                            label: 'Түр хаах',
                            icon: Icons.pause_rounded,
                            onPressed: c.busy ? null : () => _toggleSuspended(tenant),
                          ),
                  ),
                ],
              )
            : null,
        body: AsyncStateView<SystemTenantDetail>(
          state: c.state,
          onRetry: c.load,
          builder: (context, tenant) => RefreshIndicator(
            onRefresh: c.load,
            child: _Content(
              tenant: tenant,
              canEdit: admin?.can(SystemPermission.tenantsEdit) ?? false,
              busy: c.busy,
              onSendCode: _sendCode,
            ),
          ),
        ),
      ),
    );
  }
}

class _Content extends StatelessWidget {
  const _Content({required this.tenant, required this.canEdit, required this.busy, required this.onSendCode});

  final SystemTenantDetail tenant;
  final bool canEdit;
  final bool busy;
  final VoidCallback onSendCode;

  @override
  Widget build(BuildContext context) {
    final t = CarserviceTheme.of(context);
    final branch = tenant.primaryBranch;
    final date = tenant.createdAt == null ? null : DateFormat('yyyy-MM-dd').format(tenant.createdAt!.toLocal());
    return LayoutBuilder(
      builder: (context, constraints) {
        final gutter = ((constraints.maxWidth - 720) / 2).clamp(16.0, double.infinity);
        return ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(gutter, 12, gutter, 24),
          children: [
            OpsCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tenant.name, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: t.ink)),
                  const SizedBox(height: 4),
                  Text('Регистр: ${tenant.registerNumber}', style: opsMono(context, fontSize: 12)),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      tenant.suspended
                          ? const OpsPill('Түр хаасан', tone: OpsTone.warn, icon: Icons.pause_rounded)
                          : const OpsPill('Идэвхтэй', tone: OpsTone.ok, icon: Icons.check_rounded),
                      if (tenant.ownerPending) const OpsPill('Эзэн идэвхжээгүй', tone: OpsTone.info),
                      if (tenant.isTest) const OpsPill('Тест'),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            const OpsSectionLabel('Холбоо барих'),
            const SizedBox(height: 8),
            OpsGroup(
              children: [
                OpsGroupRow(icon: Icons.phone_outlined, title: 'Утас', value: tenant.phone1),
                if (tenant.phone2 != null) OpsGroupRow(icon: Icons.phone_outlined, title: 'Утас 2', value: tenant.phone2),
                OpsGroupRow(icon: Icons.mail_outline_rounded, title: 'Имэйл', value: tenant.email ?? '—'),
              ],
            ),
            const SizedBox(height: 16),
            const OpsSectionLabel('Эзэн'),
            const SizedBox(height: 8),
            if (tenant.owners.isEmpty)
              const OpsCard(child: Text('Эзэн олдсонгүй'))
            else
              for (final owner in tenant.owners) ...[
                OpsGroup(
                  children: [
                    OpsGroupRow(icon: Icons.person_outline_rounded, title: owner.fullName, value: owner.phone),
                    OpsGroupRow(
                      icon: owner.activated ? Icons.verified_outlined : Icons.hourglass_empty_rounded,
                      title: owner.activated ? 'Нэвтрэх эрх идэвхжсэн' : 'Нууц үг тохируулаагүй',
                      tone: owner.activated ? OpsTone.ok : OpsTone.info,
                    ),
                  ],
                ),
                if (!owner.activated && canEdit) ...[
                  const SizedBox(height: 8),
                  OpsSecondaryButton(
                    key: const ValueKey('system_send_activation_code'),
                    label: 'SMS код илгээх',
                    icon: Icons.sms_outlined,
                    onPressed: busy ? null : onSendCode,
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Эзэн кодоо апп-д оруулж нууц үгээ өөрөө тохируулна — нууц үгийг ажилтан мэдэхгүй.',
                      style: TextStyle(fontSize: 12, color: t.mutedText3),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
              ],
            const SizedBox(height: 8),
            const OpsSectionLabel('Үндсэн салбар'),
            const SizedBox(height: 8),
            if (branch == null)
              const OpsCard(child: Text('Салбар олдсонгүй'))
            else
              OpsGroup(
                children: [
                  OpsGroupRow(icon: Icons.place_outlined, title: branch.addressLine ?? 'Хаяг оруулаагүй'),
                  if (branch.phone != null)
                    OpsGroupRow(icon: Icons.phone_outlined, title: 'Салбарын утас', value: branch.phone),
                  if (branch.hasLocation)
                    OpsGroupRow(
                      key: const ValueKey('system_open_map'),
                      icon: Icons.map_outlined,
                      title: 'Газрын зураг дээр харах',
                      value: '${branch.latitude!.toStringAsFixed(5)}, ${branch.longitude!.toStringAsFixed(5)}',
                      onTap: () => launchUrl(
                        Uri.parse(
                          'https://www.google.com/maps/search/?api=1&query=${branch.latitude},${branch.longitude}',
                        ),
                        mode: LaunchMode.externalApplication,
                      ),
                    ),
                ],
              ),
            const SizedBox(height: 16),
            const OpsSectionLabel('Тойм'),
            const SizedBox(height: 8),
            OpsGroup(
              children: [
                OpsGroupRow(icon: Icons.workspace_premium_outlined, title: 'Багц', value: tenant.plan),
                OpsGroupRow(icon: Icons.store_mall_directory_outlined, title: 'Салбар', value: '${tenant.branchCount}'),
                OpsGroupRow(icon: Icons.groups_outlined, title: 'Ажилтан', value: '${tenant.employeeCount}'),
                OpsGroupRow(
                  icon: Icons.event_available_outlined,
                  title: 'Онлайн цаг захиалга',
                  value: tenant.acceptsOnlineBooking ? 'Авдаг' : 'Авдаггүй',
                ),
                if (date != null) OpsGroupRow(icon: Icons.calendar_today_outlined, title: 'Бүртгэсэн', value: date),
              ],
            ),
          ],
        );
      },
    );
  }
}
