import 'package:material_ui/material_ui.dart';

import '../../../core/formatting/formatters.dart';
import '../../sales/domain/money.dart';
import '../domain/receipt_data.dart';

/// A receipt drawn like a thermal paper slip. Used for the on-screen preview
/// and as the image source for ESC/POS thermal printers, so Amharic text
/// prints correctly even when the printer has no Ethiopic font.
class ReceiptView extends StatelessWidget {
  const ReceiptView({super.key, required this.data, this.width = 300});

  final ReceiptData data;
  final double width;

  @override
  Widget build(BuildContext context) {
    final currency = data.currency;
    String money(int cents) =>
        Formatters.money(cents / 100, currency: currency);

    return Container(
      width: width,
      color: Colors.white,
      padding: const EdgeInsets.all(12),
      child: DefaultTextStyle(
        style: const TextStyle(
          color: Colors.black,
          fontSize: 12.5,
          height: 1.35,
          fontFamily: 'Roboto',
          fontFamilyFallback: ['NotoEthiopic'],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (data.isCopy ||
                data.isEdited ||
                data.isPending ||
                data.isPreview ||
                data.isVoided) ...[
              _Banner(
                text: data.isVoided
                    ? 'VOIDED'
                    : data.isPreview
                    ? 'PREVIEW - NOT SAVED YET'
                    : data.isPending
                    ? 'PENDING - NOT SYNCED'
                    : data.isEdited
                    ? (data.isCopy ? 'EDITED  •  COPY' : 'EDITED')
                    : 'COPY',
              ),
              const SizedBox(height: 8),
            ],
            if (data.logoUrl != null && data.logoUrl!.isNotEmpty) ...[
              Center(
                child: Image.network(
                  data.logoUrl!,
                  height: 52,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
              const SizedBox(height: 6),
            ],
            Text(
              data.brandName,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                fontFamilyFallback: ['NotoEthiopic'],
              ),
            ),
            if (data.shopName.isNotEmpty)
              Text(
                data.shopName,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13),
              ),
            if (_present(data.shopAddress))
              Text(
                data.shopAddress!,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11.5),
              ),
            if (_present(data.shopPhone))
              Text(
                'Tel: ${data.shopPhone}',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11.5),
              ),
            if (_present(data.address))
              Text(
                data.address!,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11.5),
              ),
            if (_present(data.phone))
              Text(
                'Tel: ${data.phone}',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11.5),
              ),
            if (_present(data.tin))
              Text(
                'TIN: ${data.tin}',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11.5),
              ),
            const _Dashes(),
            _KeyValue(label: 'Receipt', value: data.receiptNumber),
            _KeyValue(label: 'Date', value: Formatters.dateTime(data.dateTime)),
            _KeyValue(label: 'Cashier', value: data.cashierName),
            if (data.isVoided && _present(data.voidReason))
              _KeyValue(label: 'Void reason', value: data.voidReason!),
            const _Dashes(),
            for (final line in data.lines) ...[
              Text(
                line.name,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 12.5,
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      [
                        if (line.categoryName.isNotEmpty) line.categoryName,
                        '${Qty.milliToText(line.qtyMilli)} ${line.unit} x '
                            '${Money.centsToText(line.unitPriceCents)}',
                      ].join('  '),
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    Money.centsToText(line.lineTotalCents),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
            ],
            const _Dashes(),
            _KeyValue(
              label: 'Subtotal',
              value: Money.centsToText(data.subtotalCents),
            ),
            if (data.discountCents > 0)
              _KeyValue(
                label: 'Discount',
                value: '-${Money.centsToText(data.discountCents)}',
              ),
            if (data.taxCents > 0)
              _KeyValue(label: 'Tax', value: Money.centsToText(data.taxCents)),
            const SizedBox(height: 2),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'TOTAL',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                ),
                Text(
                  money(data.totalCents),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            const _Dashes(),
            _KeyValue(label: 'Payment', value: data.paymentLabel),
            if (_present(data.paymentReference))
              _KeyValue(label: 'Reference', value: data.paymentReference!),
            if (data.isCash) ...[
              _KeyValue(
                label: 'Cash',
                value: Money.centsToText(data.cashReceivedCents),
              ),
              _KeyValue(
                label: 'Change',
                value: Money.centsToText(data.changeCents),
              ),
            ],
            const _Dashes(),
            if (_present(data.footer))
              Text(
                data.footer,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12),
              ),
            const SizedBox(height: 4),
            const Text(
              'Alfiya',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 10, color: Colors.black54),
            ),
          ],
        ),
      ),
    );
  }

  static bool _present(String? value) =>
      value != null && value.trim().isNotEmpty;
}

class _Dashes extends StatelessWidget {
  const _Dashes();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 6),
      child: Text(
        '--------------------------------',
        maxLines: 1,
        overflow: TextOverflow.clip,
        style: TextStyle(fontSize: 9, letterSpacing: 0.5, height: 1.1),
      ),
    );
  }
}

class _KeyValue extends StatelessWidget {
  const _KeyValue({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Text(label, style: const TextStyle(fontSize: 11.5))),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
          ),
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
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.black, width: 1.2),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.2,
        ),
      ),
    );
  }
}
