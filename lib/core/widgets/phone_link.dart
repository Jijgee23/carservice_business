import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:carservice_business/app/theme/app_theme.dart';
import 'package:carservice_business/core/widgets/dialogs/message.dart';

/// Opens the dialer for [phone]. No `canLaunchUrl` first: it only answers for
/// schemes declared in the Android `<queries>` / iOS
/// `LSApplicationQueriesSchemes`, while `launchUrl` itself works without.
Future<void> callPhone(String phone) async {
  final number = phone.trim();
  if (number.isEmpty) return;
  var launched = false;
  try {
    launched = await launchUrl(Uri(scheme: 'tel', path: number));
  } catch (_) {
    launched = false;
  }
  if (!launched) messageError('Залгах боломжгүй байна. Дугаар: $number');
}

/// Copies [phone] to the clipboard and says so.
Future<void> copyPhone(String phone) async {
  await Clipboard.setData(ClipboardData(text: phone.trim()));
  messageComplete('Утасны дугаар хуулагдлаа');
}

/// A phone number that calls on tap and copies on long-press, with a small
/// call icon so it reads as tappable. Use it wherever a customer's phone is
/// shown, so staff can reach the customer from any screen.
class PhoneLink extends StatelessWidget {
  const PhoneLink(
    this.phone, {
    super.key,
    this.style,
    this.color,
    this.iconSize = 14,
  });

  final String phone;
  final TextStyle? style;

  /// Text and icon colour; defaults to the accent colour.
  final Color? color;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final tint = color ?? context.colors.accent;
    final base = style ?? context.textStyles.caption;
    return Semantics(
      button: true,
      label: 'Залгах $phone',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppDimens.radiusSM),
        onTap: () => callPhone(phone),
        onLongPress: () => copyPhone(phone),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.call_outlined, size: iconSize, color: tint),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  phone,
                  overflow: TextOverflow.ellipsis,
                  style: base.copyWith(
                    color: tint,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
