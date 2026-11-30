import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import 'common.dart';

class TxTile extends StatelessWidget {
  final Tx tx;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  /// Hiện cả ngày (dd/MM) cạnh giờ - dùng cho danh sách không chia nhóm theo ngày.
  final bool showDate;
  const TxTile({super.key, required this.tx, this.onTap, this.onLongPress, this.selected = false, this.showDate = false});

  @override
  Widget build(BuildContext context) {
    final Widget leading;
    if (selected) {
      leading = CircleAvatar(backgroundColor: context.cs.primary, child: Icon(Icons.check, color: context.cs.onPrimary));
    } else if (tx.isTransfer) {
      leading = Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: context.cs.onSurfaceVariant.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(12.8),
        ),
        child: Icon(Icons.swap_horiz_rounded, color: context.cs.onSurface, size: 22),
      );
    } else {
      leading = CategoryIcon(icon: tx.categoryIcon, color: tx.categoryColor);
    }

    final String subtitleText;
    if (tx.isTransfer) {
      final notePart = (tx.note != null && tx.note!.isNotEmpty) ? 'Chuyển khoản · ${tx.note}' : 'Chuyển khoản';
      subtitleText = showDate
          ? '${fmtDayMonth(tx.occurredAt)} ${fmtTime(tx.occurredAt)} · $notePart'
          : '$notePart · ${fmtTime(tx.occurredAt)}';
    } else {
      subtitleText = showDate
          ? '${fmtDayMonth(tx.occurredAt)} ${fmtTime(tx.occurredAt)} · ${tx.categoryName} · ${tx.walletName}'
          : '${tx.categoryName} · ${tx.walletName} · ${fmtTime(tx.occurredAt)}';
    }

    return ListTile(
      selected: selected,
      onTap: onTap,
      onLongPress: onLongPress,
      leading: leading,
      title: Text(tx.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Row(children: [
        Flexible(
          child: Text(
            subtitleText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: context.muted, fontSize: 12.5),
          ),
        ),
        if (tx.attachmentCount > 0) ...[
          const SizedBox(width: 6),
          Icon(Icons.photo_outlined, size: 14, color: context.muted),
          Text('${tx.attachmentCount}', style: TextStyle(color: context.muted, fontSize: 12)),
        ],
        if (tx.source == 'ai') ...[
          const SizedBox(width: 6),
          Icon(Icons.auto_awesome, size: 13, color: context.muted),
        ],
      ]),
      trailing: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.38),
        child: tx.isTransfer
            ? Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Money(
                      tx.amount,
                      currency: tx.walletCurrency,
                      style: TextStyle(fontWeight: FontWeight.w700, color: context.cs.onSurface),
                    ),
                  ),
                  if (tx.isCrossCurrencyTransfer && tx.toAmount != null)
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text('→ ', style: TextStyle(fontSize: 11.5, color: context.muted)),
                        Money(
                          tx.toAmount!,
                          currency: tx.toWalletCurrency ?? 'VND',
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: context.muted),
                        ),
                      ]),
                    ),
                ],
              )
            : FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Money(
                  tx.signed,
                  currency: tx.walletCurrency,
                  colored: true,
                  sign: true,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
      ),
    );
  }
}
