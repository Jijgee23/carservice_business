import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:carservice_business/app/theme/app_theme.dart';
import 'package:carservice_business/core/widgets/common/ops_kit.dart';
import 'package:carservice_business/core/widgets/dialogs/message.dart';
import 'package:carservice_business/features/auth/presentation/widgets/auth_widgets.dart';
import 'package:carservice_business/features/system/domain/system_repository.dart';
import 'package:carservice_business/features/system/presentation/controllers/system_password_controller.dart';

/// Change the system admin's own password. System staff get their first
/// password from the platform admin, so this is the place to replace it.
/// Pops `true` once changed (the server then signs the other devices out).
class SystemPasswordScreen extends StatelessWidget {
  const SystemPasswordScreen({super.key, this.repository});

  final SystemRepository? repository;

  @override
  Widget build(BuildContext context) => ChangeNotifierProvider(
    create: (_) => SystemPasswordController(repo: repository),
    child: const _Body(),
  );
}

class _Body extends StatefulWidget {
  const _Body();

  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> {
  bool _obscure = true;

  Future<void> _submit() async {
    final c = context.read<SystemPasswordController>();
    FocusScope.of(context).unfocus();
    final navigator = Navigator.of(context);
    if (await c.submit()) {
      messageComplete('Нууц үг солигдлоо. Бусад төхөөрөмжөөс гарсан.');
      navigator.pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<SystemPasswordController>();
    final t = CarserviceTheme.of(context);

    Widget field({
      required String key,
      required String label,
      required TextEditingController controller,
      required String errorKey,
      bool toggle = false,
      bool autofocus = false,
    }) {
      final error = c.error(errorKey);
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AuthFieldLabel(label),
            const SizedBox(height: 8),
            AuthPasswordField(
              fieldKey: ValueKey(key),
              controller: controller,
              obscure: _obscure,
              onToggle: toggle ? () => setState(() => _obscure = !_obscure) : null,
              hint: '••••••••',
              autofocus: autofocus,
              error: error != null,
              textInputAction: TextInputAction.next,
              onChanged: (_) => c.clearError(errorKey),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 4),
                child: Text(error, style: TextStyle(fontSize: 12, color: t.danger)),
              ),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: context.colors.background,
      appBar: AppBar(title: const Text('Нууц үг солих')),
      bottomNavigationBar: OpsBottomActionBar(
        children: [
          Expanded(
            child: OpsPrimaryButton(
              key: const ValueKey('system_password_submit'),
              label: 'Солих',
              icon: Icons.lock_reset_rounded,
              loading: c.saving,
              onPressed: _submit,
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          AuthErrorBanner(text: c.errorText),
          field(
            key: 'system_password_current',
            label: 'Одоогийн нууц үг',
            controller: c.currentCtrl,
            errorKey: 'currentPassword',
            toggle: true,
            autofocus: true,
          ),
          field(
            key: 'system_password_new',
            label: 'Шинэ нууц үг (${SystemPasswordController.minLength}+ тэмдэгт)',
            controller: c.newCtrl,
            errorKey: 'newPassword',
          ),
          field(
            key: 'system_password_confirm',
            label: 'Шинэ нууц үг давтах',
            controller: c.confirmCtrl,
            errorKey: 'confirmPassword',
          ),
          Text(
            'Нууц үгээ сольсны дараа бусад бүх төхөөрөмж дээрх нэвтрэлт хаагдана.',
            style: TextStyle(fontSize: 12, color: t.mutedText3),
          ),
        ],
      ),
    );
  }
}
