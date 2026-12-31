import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/cashier_shell.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/state_views.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../printing/data/printer_settings_repository.dart';
import '../../printing/data/printing_service.dart';
import '../../printing/domain/receipt_data.dart';
import '../../printing/presentation/receipt_widget.dart';
import '../../sales/data/sale_catalog_repository.dart';
import '../../sales/data/sales_repository.dart';
import '../../sales/domain/sale.dart';
import '../../settings/data/settings_repository.dart';
import '../../settings/domain/shop_settings.dart';
import '../../shops/domain/shop.dart';
import '../../voids/data/void_repository.dart';
import '../../voids/domain/void_request.dart';

final saleDetailProvider = FutureProvider.autoDispose
    .family<SaleWithItems?, String>(
      (ref, id) => ref.watch(salesRepositoryProvider).getSale(id),
    );

/// One receipt, for the cashier and the admin: the full digital receipt,
/// saved from the receipt snapshot, with Print and Back buttons.
class ReceiptDetailScreen extends ConsumerWidget {
  const ReceiptDetailScreen({
    super.key,
    required this.saleId,
    this.adminMode = false,
  });

  final String saleId;
  final bool adminMode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detail = ref.watch(saleDetailProvider(saleId));
    final profile = ref.watch(currentProfileProvider);
    final currentPath = adminMode ? '/admin/receipts' : '/cashier/receipts';
    final listPath = adminMode ? '/admin/receipts' : '/cashier/receipts';

    final body = Padding(
      padding: pagePadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextButton.icon(
            onPressed: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go(listPath);
              }
            },
            icon: const Icon(Icons.arrow_back),
            label: const Text('Back'),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: AsyncValueView<SaleWithItems?>(
              value: detail,
              onRetry: () => ref.invalidate(saleDetailProvider(saleId)),
              builder: (context, data) {
                if (data == null) {
                  return const EmptyView(
                    icon: Icons.receipt_long_outlined,
                    title: 'Receipt not found',
                    message: 'This receipt is not available for your account.',
                  );
                }
                return _ReceiptBody(
                  data: data,
                  adminMode: adminMode,
                  canReprint: adminMode || (profile?.canReprint ?? false),
                );
              },
            ),
          ),
        ],
      ),
    );

    return adminMode
        ? AdminShell(currentPath: currentPath, child: body)
        : CashierShell(currentPath: currentPath, child: body);
  }
}

class _ReceiptBody extends ConsumerWidget {
  const _ReceiptBody({
    required this.data,
    required this.adminMode,
    required this.canReprint,
  });

  final SaleWithItems data;
  final bool adminMode;
  final bool canReprint;

  Future<void> _reprint(
    BuildContext context,
    WidgetRef ref,
    ReceiptData receipt,
  ) async {
    try {
      final settings = await ref.read(printerSettingsProvider.future);
      if (!context.mounted) return;
      await ref
          .read(printingServiceProvider)
          .printReceipt(
            context: context,
            data: receipt.asCopy(),
            settings: settings,
          );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Copy sent to the printer.')),
        );
      }
    } on PrintFailure catch (failure) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(failure.message),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not print. Check the printer and try again.'),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  Future<void> _requestVoid(
    BuildContext context,
    WidgetRef ref,
    Sale sale,
  ) async {
    final controller = TextEditingController();
    String? errorText;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text('Request void for ${sale.receiptNumber}?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Your admin will check the request. If it is approved, the '
                'sale is marked voided and the stock goes back.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                autofocus: true,
                maxLines: 3,
                maxLength: 500,
                decoration: InputDecoration(
                  labelText: 'Reason',
                  errorText: errorText,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final text = controller.text.trim();
                if (text.length < 3) {
                  setDialogState(
                    () =>
                        errorText = 'Write a reason with 3 characters or more.',
                  );
                  return;
                }
                Navigator.of(dialogContext).pop(true);
              },
              child: const Text('Send request'),
            ),
          ],
        ),
      ),
    );
    final reason = controller.text.trim();
    controller.dispose();
    if (confirmed != true) return;
    try {
      await ref.read(voidRepositoryProvider).requestVoid(sale.id, reason);
      ref.invalidate(voidRequestsProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Void request sent to the admin.')),
        );
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(mapError(error).message),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  Future<void> _deletePhoto(
    BuildContext context,
    WidgetRef ref,
    Sale sale,
    String path,
  ) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Delete transfer photo?',
      message:
          'The photo is removed from this receipt and from storage. The '
          'receipt stays.',
      confirmLabel: 'Delete photo',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    try {
      await ref
          .read(salesRepositoryProvider)
          .deleteSalePaymentPhoto(saleId: sale.id, path: path);
      if (!context.mounted) return;
      ref.invalidate(saleDetailProvider(sale.id));
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Transfer photo deleted.')));
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(mapError(error).message),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings =
        ref.watch(shopSettingsProvider).value ?? ShopSettings.defaults;
    final requests =
        ref.watch(voidRequestsProvider).value ?? const <VoidRequest>[];
    final catalog = ref.watch(saleCatalogProvider).value;
    final profile = ref.watch(currentProfileProvider);

    VoidRequest? latestRequest;
    for (final r in requests) {
      if (r.saleId == data.sale.id) {
        latestRequest = r;
        break;
      }
    }

    {
      final shop =
          catalog?.shop ??
          Shop(
            id: data.sale.shopId,
            name: data.sale.shopName ?? 'Shop',
            address: null,
            phone: null,
            isActive: true,
          );
      // The snapshot saved at the time of sale is used, so later settings
      // or price changes never alter this receipt.
      final receipt = ReceiptData.fromSale(
        sale: data,
        settings: settings,
        shop: shop,
        cashierName: profile?.fullName ?? '',
      );
      final sale = data.sale;
      final pendingRequest = latestRequest?.status == VoidStatus.pending;
      final canRequestVoid = !adminMode && !sale.isVoided && !pendingRequest;

      return LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 860;
          final preview = Center(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Material(
                    elevation: 1,
                    color: Colors.white,
                    child: ReceiptView(data: receipt, width: 320),
                  ),
                  if ((receipt.paymentPhotoPath ?? '').isNotEmpty) ...[
                    const SizedBox(height: 12),
                    _TransferPhoto(
                      path: receipt.paymentPhotoPath!,
                      onDelete: adminMode
                          ? () => _deletePhoto(
                              context,
                              ref,
                              sale,
                              receipt.paymentPhotoPath!,
                            )
                          : null,
                    ),
                  ],
                ],
              ),
            ),
          );
          final actions = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (sale.isVoided)
                _StatusCard(
                  color: const Color(0xFFFADAD7),
                  icon: Icons.block,
                  title: 'This sale is voided',
                  message: sale.voidReason == null
                      ? 'Stock was returned.'
                      : 'Reason: ${sale.voidReason}',
                ),
              if (pendingRequest)
                const _StatusCard(
                  color: Color(0xFFFFF6E5),
                  icon: Icons.hourglass_top,
                  title: 'Void request waiting',
                  message: 'Your admin will review the request soon.',
                ),
              if (latestRequest?.status == VoidStatus.rejected)
                _StatusCard(
                  color: const Color(0xFFFADAD7),
                  icon: Icons.close,
                  title: 'Void request rejected',
                  message:
                      latestRequest?.reviewNote == null ||
                          latestRequest!.reviewNote!.isEmpty
                      ? 'The sale stays completed.'
                      : 'Note: ${latestRequest.reviewNote}',
                ),
              if ((latestRequest?.status == VoidStatus.approved) &&
                  !sale.isVoided)
                const _StatusCard(
                  color: Color(0xFFD7EFE3),
                  icon: Icons.check_circle_outline,
                  title: 'Void approved',
                  message: 'The sale is voided and stock is restored.',
                ),
              const SizedBox(height: 12),
              FilledButton.icon(
                key: const Key('receipt_print'),
                onPressed: canReprint
                    ? () => _reprint(context, ref, receipt)
                    : null,
                icon: const Icon(Icons.print),
                label: Text(adminMode ? 'Print copy' : 'Reprint copy'),
              ),
              if (!canReprint)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    'Your admin has not given you the reprint permission.',
                    style: TextStyle(fontSize: 13, color: AppColors.textMuted),
                  ),
                ),
              const SizedBox(height: 12),
              if (canRequestVoid)
                OutlinedButton.icon(
                  onPressed: () => _requestVoid(context, ref, sale),
                  icon: const Icon(Icons.assignment_return_outlined),
                  label: const Text('Request void'),
                ),
              const SizedBox(height: 12),
              const Text(
                'A reprint is marked COPY. You cannot edit or delete a sale; '
                'only the admin can approve a void.',
                style: TextStyle(fontSize: 13, color: AppColors.textMuted),
              ),
            ],
          );
          if (wide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: preview),
                const SizedBox(width: 24),
                SizedBox(width: 340, child: actions),
              ],
            );
          }
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(alignment: Alignment.topCenter, child: preview),
                const SizedBox(height: 20),
                actions,
                const SizedBox(height: 24),
              ],
            ),
          );
        },
      );
    }
  }
}

/// The transfer photo saved with the sale. Only the admin and the selling
/// cashier can open the private payment-proofs bucket.
class _TransferPhoto extends ConsumerWidget {
  const _TransferPhoto({required this.path, this.onDelete});

  final String path;
  final VoidCallback? onDelete;

  void _openFull(BuildContext context, String url) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        insetPadding: const EdgeInsets.all(12),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: InteractiveViewer(
                minScale: 0.5,
                maxScale: 5,
                child: Image.network(
                  url,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) =>
                      const Text('Could not load the transfer photo.'),
                ),
              ),
            ),
            Positioned(
              top: 4,
              right: 4,
              child: IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.of(dialogContext).pop(),
                icon: const Icon(Icons.close),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return FutureBuilder<String?>(
      future: ref.read(salesRepositoryProvider).paymentProofUrl(path),
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const SizedBox(
            width: 200,
            height: 60,
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          );
        }
        final url = snapshot.data;
        if (url == null) {
          return const Text(
            'The transfer photo is not available now.',
            style: TextStyle(fontSize: 13, color: AppColors.textMuted),
          );
        }
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Transfer photo',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: 460,
                    maxHeight: 480,
                  ),
                  child: GestureDetector(
                    onTap: () => _openFull(context, url),
                    child: Image.network(
                      url,
                      key: const Key('transfer_photo_image'),
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) =>
                          const Text('Could not load the transfer photo.'),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                TextButton.icon(
                  onPressed: () => _openFull(context, url),
                  icon: const Icon(Icons.fullscreen, size: 18),
                  label: const Text('View full photo'),
                ),
                if (onDelete != null)
                  OutlinedButton.icon(
                    key: const Key('transfer_photo_delete'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.danger,
                    ),
                    onPressed: onDelete,
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Delete photo'),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.color,
    required this.icon,
    required this.title,
    required this.message,
  });

  final Color color;
  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: AppColors.text),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(message, style: const TextStyle(fontSize: 13.5)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
