import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import 'package:carservice_business/app/theme/app_theme.dart';
import 'package:carservice_business/core/utils/result.dart';
import 'package:carservice_business/core/widgets/common/common_widgets.dart';
import 'package:carservice_business/core/widgets/common/ops_kit.dart';
import 'package:carservice_business/core/widgets/dialogs/confirm_sheet.dart';
import 'package:carservice_business/core/widgets/dialogs/message.dart';
import 'package:carservice_business/features/branches/presentation/screens/branch_location_picker_screen.dart';
import 'package:carservice_business/features/system/domain/system_models.dart';
import 'package:carservice_business/features/system/domain/system_repository.dart';
import 'package:carservice_business/features/system/presentation/controllers/system_tenant_form_controller.dart';

/// Register a tenant ([existing] null; pops [SystemTenantRegistered]) or edit
/// one's information ([existing] set; pops [SystemTenantUpdated]).
///
/// Registration takes no password: after it succeeds the admin may text the
/// owner an activation code, and the owner sets the password themselves.
class SystemTenantFormScreen extends StatelessWidget {
  const SystemTenantFormScreen({super.key, this.repository, this.existing, this.pickLocation});

  final SystemRepository? repository;
  final SystemTenantDetail? existing;

  /// Opens the map picker; defaults to [BranchLocationPickerScreen]. Tests
  /// inject a fake so no map is built.
  final Future<LatLng?> Function(BuildContext context, LatLng? initial)? pickLocation;

  @override
  Widget build(BuildContext context) => ChangeNotifierProvider(
    create: (_) => SystemTenantFormController(repo: repository, existing: existing),
    child: _Body(pickLocation: pickLocation),
  );
}

class _Body extends StatelessWidget {
  const _Body({required this.pickLocation});

  final Future<LatLng?> Function(BuildContext context, LatLng? initial)? pickLocation;

  Future<void> _pick(BuildContext context) async {
    final c = context.read<SystemTenantFormController>();
    final initial = c.hasLocation ? LatLng(c.latitude!, c.longitude!) : null;
    final picked = pickLocation != null
        ? await pickLocation!(context, initial)
        : await Navigator.of(context).push<LatLng>(
            MaterialPageRoute(builder: (_) => BranchLocationPickerScreen(initial: initial)),
          );
    if (picked != null) c.setLocation(picked.latitude, picked.longitude);
  }

  Future<void> _submit(BuildContext context) async {
    final c = context.read<SystemTenantFormController>();
    FocusScope.of(context).unfocus();
    final navigator = Navigator.of(context);
    if (c.isEdit) {
      final updated = await c.submitEdit();
      if (updated != null) navigator.pop(updated);
      return;
    }
    final registered = await c.submitCreate();
    if (registered == null || !context.mounted) return;
    messageComplete('«${registered.tenant.name}» бүртгэгдлээ.');
    await _offerActivationCode(context, c, registered);
    if (context.mounted) navigator.pop(registered);
  }

  /// The owner has no password yet: offer the SMS code right away. Declining
  /// is fine — the detail screen keeps the same action.
  Future<void> _offerActivationCode(
    BuildContext context,
    SystemTenantFormController c,
    SystemTenantRegistered registered,
  ) async {
    if (registered.tenant.id.isEmpty) return;
    await ConfirmSheet.show(
      context,
      title: 'Эзэнд идэвхжүүлэх код илгээх үү?',
      message:
          '${registered.ownerPhone} дугаарт SMS код очно. Эзэн кодоо апп-д оруулж нууц үгээ өөрөө тохируулна.',
      confirmLabel: 'Илгээх',
      cancelLabel: 'Дараа',
      icon: Icons.sms_outlined,
      onConfirm: () async {
        final result = await c.repository.sendActivationCode(registered.tenant.id);
        switch (result) {
          case Ok():
            messageComplete('Идэвхжүүлэх код илгээгдлээ.');
          case Err(:final error):
            messageError(error.display);
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<SystemTenantFormController>();
    final t = CarserviceTheme.of(context);
    final banner = c.errorText ?? c.error('_');
    return Scaffold(
      backgroundColor: context.colors.background,
      appBar: AppBar(title: Text(c.isEdit ? 'Мэдээлэл засах' : 'Харилцагч бүртгэх')),
      bottomNavigationBar: OpsBottomActionBar(
        children: [
          Expanded(
            child: OpsPrimaryButton(
              key: const ValueKey('system_form_submit'),
              label: c.isEdit ? 'Хадгалах' : 'Бүртгэх',
              icon: c.isEdit ? Icons.check_rounded : Icons.add_business_rounded,
              loading: c.saving,
              onPressed: () => _submit(context),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          if (banner != null) ...[
            _Banner(text: banner),
            const SizedBox(height: 12),
          ],
          const OpsSectionLabel('Үндсэн мэдээлэл'),
          const SizedBox(height: 8),
          AppTextField(
            key: const ValueKey('system_field_regno'),
            label: 'Регистр',
            hint: c.isEdit ? null : 'Байгууллага: 7 тоо · Хувь хүн: ҮҮ99993333',
            controller: c.regnoCtrl,
            textCapitalization: TextCapitalization.characters,
            errorText: c.error(SystemFormField.registerNumber),
            onChanged: (_) => c.onRegnoChanged(),
            suffixIcon: c.lookingUp
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : (c.lookupFound ? Icon(Icons.verified_outlined, color: t.ok) : null),
          ),
          const SizedBox(height: 12),
          AppTextField(
            key: const ValueKey('system_field_name'),
            label: c.isPerson ? 'Овог нэр' : 'Байгууллагын нэр',
            controller: c.nameCtrl,
            textCapitalization: TextCapitalization.words,
            errorText: c.error(SystemFormField.name),
            onChanged: (_) => c.onNameChanged(),
          ),
          if (c.needsOwnerName) ...[
            const SizedBox(height: 12),
            AppTextField(
              key: const ValueKey('system_field_owner'),
              label: 'Эзний овог нэр',
              hint: 'Жишээ: Дорж Бат',
              controller: c.ownerNameCtrl,
              textCapitalization: TextCapitalization.words,
              errorText: c.error(SystemFormField.ownerName),
              onChanged: (_) => c.clearError(SystemFormField.ownerName),
            ),
          ],
          const SizedBox(height: 12),
          AppTextField(
            key: const ValueKey('system_field_phone'),
            label: c.isEdit ? 'Утас' : 'Утас (эзний нэвтрэх дугаар)',
            controller: c.phoneCtrl,
            keyboardType: TextInputType.phone,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]'))],
            errorText: c.error(SystemFormField.phone),
            onChanged: (_) => c.clearError(SystemFormField.phone),
          ),
          if (c.isEdit) ...[
            const SizedBox(height: 12),
            AppTextField(
              key: const ValueKey('system_field_phone2'),
              label: 'Утас 2',
              controller: c.phone2Ctrl,
              keyboardType: TextInputType.phone,
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]'))],
              errorText: c.error(SystemFormField.phone2),
              onChanged: (_) => c.clearError(SystemFormField.phone2),
            ),
          ],
          const SizedBox(height: 12),
          AppTextField(
            key: const ValueKey('system_field_email'),
            label: 'Имэйл (заавал биш)',
            controller: c.emailCtrl,
            keyboardType: TextInputType.emailAddress,
            errorText: c.error(SystemFormField.email),
            onChanged: (_) => c.clearError(SystemFormField.email),
          ),
          if (c.isEdit) ...[
            const SizedBox(height: 4),
            SwitchListTile(
              key: const ValueKey('system_field_online_booking'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Онлайн цаг захиалга авдаг'),
              subtitle: const Text('Багц дэмжихгүй бол асаах боломжгүй'),
              value: c.acceptsOnlineBooking,
              onChanged: c.saving ? null : c.setAcceptsOnlineBooking,
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                'Эзний нэвтрэх утас, имэйлийг эзэн өөрөө профайлаасаа солино.',
                style: TextStyle(fontSize: 12, color: t.mutedText3),
              ),
            ),
          ],
          const SizedBox(height: 20),
          const OpsSectionLabel('Үндсэн салбарын байршил'),
          const SizedBox(height: 8),
          _LocationCard(controller: c, onPick: () => _pick(context)),
          const SizedBox(height: 12),
          AppTextField(
            key: const ValueKey('system_field_city'),
            label: 'Хот / Аймаг',
            controller: c.cityCtrl,
            errorText: c.error(SystemFormField.city),
            onChanged: (_) => c.onAddressEdited(SystemFormField.city),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: AppTextField(
                  key: const ValueKey('system_field_district'),
                  label: 'Дүүрэг / Сум',
                  controller: c.districtCtrl,
                  errorText: c.error(SystemFormField.district),
                  onChanged: (_) => c.onAddressEdited(SystemFormField.district),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AppTextField(
                  key: const ValueKey('system_field_khoroo'),
                  label: 'Хороо / Баг',
                  controller: c.khorooCtrl,
                  errorText: c.error(SystemFormField.khoroo),
                  onChanged: (_) => c.onAddressEdited(SystemFormField.khoroo),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          AppTextField(
            key: const ValueKey('system_field_address'),
            label: 'Дэлгэрэнгүй хаяг',
            controller: c.addressCtrl,
            errorText: c.error(SystemFormField.address),
            onChanged: (_) => c.onAddressEdited(SystemFormField.address),
          ),
          if (c.isEdit) ...[
            const SizedBox(height: 12),
            AppTextField(
              key: const ValueKey('system_field_branch_phone'),
              label: 'Салбарын утас',
              controller: c.branchPhoneCtrl,
              keyboardType: TextInputType.phone,
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]'))],
              errorText: c.error(SystemFormField.branchPhone),
              onChanged: (_) => c.clearError(SystemFormField.branchPhone),
            ),
          ],
        ],
      ),
    );
  }
}

class _LocationCard extends StatelessWidget {
  const _LocationCard({required this.controller, required this.onPick});

  final SystemTenantFormController controller;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final t = CarserviceTheme.of(context);
    final error = controller.error(SystemFormField.location);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OpsCard(
          key: const ValueKey('system_pick_location'),
          onTap: onPick,
          borderColor: error == null ? null : t.danger,
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Icon(controller.hasLocation ? Icons.place_rounded : Icons.add_location_alt_outlined, color: t.accent),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      controller.hasLocation ? 'Байршил сонгогдсон' : 'Газрын зураг дээр сонгох',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: t.ink),
                    ),
                    if (controller.hasLocation)
                      Text(
                        '${controller.latitude!.toStringAsFixed(5)}, ${controller.longitude!.toStringAsFixed(5)}'
                        '${controller.resolvingAddress ? ' · хаяг хайж байна…' : ''}',
                        style: opsMono(context, fontSize: 12),
                      ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: t.mutedText3),
            ],
          ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            child: Text(error, style: TextStyle(fontSize: 12, color: t.danger)),
          ),
      ],
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = CarserviceTheme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.colors.dangerBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: t.danger.withValues(alpha: 0.4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: 18, color: t.danger),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: TextStyle(fontSize: 13, color: t.danger))),
        ],
      ),
    );
  }
}
