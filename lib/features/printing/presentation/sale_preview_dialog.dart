import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../sales/presentation/transfer_photo_view.dart';
import '../domain/receipt_data.dart';
import 'receipt_widget.dart';

/// What the user chose in the receipt preview dialog.
enum SalePreviewAction { edit, confirm, print }

/// Digital receipt preview shown BEFORE the sale is saved.
/// The user can go back and edit, confirm the sale, or confirm and print.
const ButtonStyle _compact = ButtonStyle(
  padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 6)),
  minimumSize: WidgetStatePropertyAll(Size(0, 48)),
);

class SalePreviewDialog extends StatelessWidget {
  const SalePreviewDialog({super.key, required this.data, this.photoBytes});

  final ReceiptData data;

  /// Transfer photo the user saved, shown with the receipt preview.
  final Uint8List? photoBytes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 760),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 8, 4),
              child: Row(
                children: [
                  const Icon(Icons.receipt_long, color: AppColors.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Receipt preview',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Back to edit',
                    onPressed: () =>
                        Navigator.of(context).pop(SalePreviewAction.edit),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.primarySoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text(
                  'This is only a preview. The sale is saved when you tap '
                  'Confirm or Print.',
                  style: TextStyle(fontSize: 13.5, color: Color(0xFF0B2B5C)),
                ),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Material(
                        elevation: 1,
                        color: Colors.white,
                        child: ReceiptView(data: data, width: 300),
                      ),
                      if (photoBytes != null) ...[
                        const SizedBox(height: 12),
                        TransferPhotoView(bytes: photoBytes),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('preview_edit'),
                      style: _compact,
                      onPressed: () =>
                          Navigator.of(context).pop(SalePreviewAction.edit),
                      child: const Text('Edit'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('preview_confirm'),
                      style: _compact,
                      onPressed: () =>
                          Navigator.of(context).pop(SalePreviewAction.confirm),
                      child: const Text('Confirm'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: FilledButton.icon(
                      key: const Key('preview_print'),
                      style: _compact,
                      onPressed: () =>
                          Navigator.of(context).pop(SalePreviewAction.print),
                      icon: const Icon(Icons.print, size: 18),
                      label: const Text('Print'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
