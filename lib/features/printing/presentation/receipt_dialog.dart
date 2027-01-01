import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../sales/presentation/transfer_photo_view.dart';
import '../data/printer_settings_repository.dart';
import '../data/printing_service.dart';
import '../domain/receipt_data.dart';
import 'receipt_widget.dart';

/// Shows a receipt with a Print button. A print failure is shown in the
/// dialog and never closes or loses the sale.
class ReceiptDialog extends ConsumerStatefulWidget {
  const ReceiptDialog({
    super.key,
    required this.data,
    required this.title,
    required this.message,
    this.messageError = false,
    this.allowPrint = true,
    this.autoPrint = false,
    this.secondaryLabel = 'New sale',
    this.onSecondary,
  });

  final ReceiptData data;
  final String title;
  final String message;
  final bool messageError;
  final bool allowPrint;

  /// When true, sends the receipt to the printer as soon as it opens.
  final bool autoPrint;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  @override
  ConsumerState<ReceiptDialog> createState() => _ReceiptDialogState();
}

class _ReceiptDialogState extends ConsumerState<ReceiptDialog> {
  bool _printing = false;
  bool _printed = false;
  String? _printError;

  @override
  void initState() {
    super.initState();
    if (widget.autoPrint && widget.allowPrint) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _print();
      });
    }
  }

  Future<void> _print() async {
    setState(() {
      _printing = true;
      _printError = null;
    });
    try {
      final settings = await ref.read(printerSettingsProvider.future);
      if (!mounted) return;
      await ref
          .read(printingServiceProvider)
          .printReceipt(
            context: context,
            data: widget.data,
            settings: settings,
          );
      if (mounted) setState(() => _printed = true);
    } on PrintFailure catch (failure) {
      if (mounted) setState(() => _printError = failure.message);
    } catch (_) {
      if (mounted) {
        setState(() {
          _printError = 'Could not print. Check the printer and try again.';
        });
      }
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  void _close() => Navigator.of(context).pop();

  void _secondary() {
    _close();
    widget.onSecondary?.call();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 720),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: _close,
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
                  color: widget.messageError
                      ? const Color(0xFFFADAD7)
                      : const Color(0xFFD7EFE3),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  widget.message,
                  style: TextStyle(
                    fontSize: 14,
                    color: widget.messageError
                        ? const Color(0xFF5C0F0A)
                        : const Color(0xFF063A25),
                  ),
                ),
              ),
            ),
            if (_printError != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFADAD7),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$_printError\nYou can try again. The receipt is saved.',
                    style: const TextStyle(
                      fontSize: 14,
                      color: Color(0xFF5C0F0A),
                    ),
                  ),
                ),
              )
            else if (_printed)
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 10, 20, 0),
                child: Row(
                  children: [
                    Icon(
                      Icons.check_circle_outline,
                      color: AppColors.success,
                      size: 20,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Sent to the printer.',
                        style: TextStyle(
                          color: AppColors.success,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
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
                        child: ReceiptView(data: widget.data, width: 300),
                      ),
                      if ((widget.data.paymentPhotoPath ?? '').isNotEmpty) ...[
                        const SizedBox(height: 12),
                        TransferPhotoView(path: widget.data.paymentPhotoPath),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 10,
                runSpacing: 10,
                children: [
                  if (widget.secondaryLabel != null)
                    OutlinedButton(
                      onPressed: _printing ? null : _secondary,
                      child: Text(widget.secondaryLabel!),
                    ),
                  if (widget.allowPrint)
                    FilledButton.icon(
                      onPressed: _printing ? null : _print,
                      icon: _printing
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.print),
                      label: Text(
                        _printing
                            ? 'Printing...'
                            : _printed
                            ? 'Print again'
                            : 'Print receipt',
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
