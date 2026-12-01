import 'package:flutter/material.dart';

import 'package:carservice_business/core/widgets/dialogs/confirm_sheet.dart';

/// Wraps a form page so the back button / back swipe asks before throwing
/// away what was typed. With nothing entered ([hasChanges] false) back works
/// as usual.
///
/// Only user-initiated pops are intercepted (`Navigator.maybePop`, the
/// AppBar back button, Android back, the iOS swipe); the form's own
/// `Navigator.pop` / `AppNav.back` after a successful save still closes it.
class UnsavedChangesGuard extends StatelessWidget {
  const UnsavedChangesGuard({
    super.key,
    required this.hasChanges,
    required this.child,
    this.message = 'Оруулсан мэдээлэл хадгалагдахгүй.',
  });

  final bool hasChanges;
  final Widget child;
  final String message;

  @override
  Widget build(BuildContext context) {
    return PopScope<Object?>(
      canPop: !hasChanges,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final leave = await ConfirmSheet.show(
          context,
          title: 'Гарах уу?',
          message: message,
          confirmLabel: 'Гарах',
          cancelLabel: 'Үргэлжлүүлэх',
          icon: Icons.edit_off_outlined,
          isDangerous: true,
        );
        if (leave && context.mounted) Navigator.of(context).pop(result);
      },
      child: child,
    );
  }
}
