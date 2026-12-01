import 'package:flutter/material.dart';

import 'package:carservice_business/app/theme/app_theme.dart';
import 'package:carservice_business/core/domain/service_catalog.dart'
    show CatalogService, ServiceKind;
import 'package:carservice_business/core/utils/money_format.dart';
import 'package:carservice_business/core/widgets/common/common_widgets.dart';
import 'package:carservice_business/core/widgets/common/ops_kit.dart';
import 'package:carservice_business/features/orders/domain/order.dart';
import 'package:carservice_business/features/orders/presentation/feature_theme.dart';

/// The shared catalog («Мэдээллийн сан» / нэгдсэн сан) in the line picker —
/// web `add-item-form.tsx` `CatalogSearchPanel` parity: searched only when
/// the tenant's own list has nothing for the query ([ownEmpty]), or when the
/// user asks («… — мэдээллийн сангаас хайх»). A picked item is sent as
/// `catalogItemId`; the server adds it to the tenant's «Үйлчилгээ» list.
class CatalogFallbackSection extends StatelessWidget {
  const CatalogFallbackSection({
    super.key,
    required this.query,
    required this.ownEmpty,
    required this.searching,
    required this.results,
    required this.onPick,
    this.error,
    this.onRetry,
    this.onManual,
    this.onClose,
  });

  final String query;

  /// The own list found nothing: the section stands in for «олдсонгүй».
  final bool ownEmpty;
  final bool searching;
  final List<CatalogService> results;
  final ValueChanged<CatalogService> onPick;
  final String? error;
  final VoidCallback? onRetry;

  /// «…-г гараар бүртгэх» when the catalog has nothing either; null without
  /// `orders.itemPrice`.
  final VoidCallback? onManual;

  /// «Хаах» — only when opened on request above the user's own results.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey('item_form_catalog_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(
              Icons.travel_explore_rounded,
              size: 18,
              color: context.opsTextSecondary,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                ownEmpty
                    ? 'Өөрийн жагсаалтад олдсонгүй — мэдээллийн сангаас'
                    : 'Мэдээллийн сангаас',
                style: context.textStyles.bodyMedium,
              ),
            ),
            const OpsPill('Нэгдсэн сан', tone: OpsTone.info),
            if (onClose != null)
              IconButton(
                tooltip: 'Хаах',
                visualDensity: VisualDensity.compact,
                onPressed: onClose,
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (searching)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox.square(
                  dimension: 16,
                  child: AppLoading(size: 14),
                ),
                const SizedBox(width: 8),
                Text(
                  'Мэдээллийн сангаас хайж байна…',
                  style: context.textStyles.caption,
                ),
              ],
            ),
          )
        else if (error != null)
          _Message(
            text: error!,
            action: onRetry == null
                ? null
                : TextButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('Дахин оролдох'),
                  ),
          )
        else if (results.isEmpty)
          _Message(
            text: ownEmpty
                ? '«$query» өөрийн жагсаалт болон мэдээллийн сангаас олдсонгүй.'
                : '«$query» мэдээллийн сангаас олдсонгүй.',
            action: onManual == null
                ? null
                : TextButton(
                    key: const ValueKey('item_form_catalog_manual'),
                    onPressed: onManual,
                    child: Text('«$query»-г гараар бүртгэх'),
                  ),
          )
        else ...[
          AppCard(
            padding: EdgeInsets.zero,
            child: ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: results.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, i) => _CatalogRow(
                item: results[i],
                onTap: () => onPick(results[i]),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Сонгосон мөр нэмэгдэхэд таны «Үйлчилгээ» жагсаалтад бүртгэгдэнэ.',
            style: context.textStyles.caption,
          ),
        ],
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text, this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Column(
      children: [
        Text(
          text,
          textAlign: TextAlign.center,
          style: context.textStyles.caption,
        ),
        ?action,
      ],
    ),
  );
}

class _CatalogRow extends StatelessWidget {
  const _CatalogRow({required this.item, required this.onTap});

  final CatalogService item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final kind = item.type == ServiceKind.GOODS ? ItemKind.PART : ItemKind.LABOR;
    final color = context.itemKindColor(kind);
    final details = [
      ?item.code,
      ?item.unit?.name,
      ?item.laborCategory?.name,
    ].join(' · ');
    return InkWell(
      key: ValueKey('item_form_catalog_${item.id}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(AppDimens.radiusSM),
              ),
              child: Text(
                kind.label,
                style: context.textStyles.label.copyWith(
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.name, style: context.textStyles.bodyMedium),
                  if (details.isNotEmpty)
                    Text(details, style: context.textStyles.caption),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              formatMoneyNum(item.price),
              style: context.textStyles.captionMedium.copyWith(
                color: context.opsAccent,
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right, size: 16, color: context.opsTextHint),
          ],
        ),
      ),
    );
  }
}
