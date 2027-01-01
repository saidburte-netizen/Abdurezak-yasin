import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../data/sales_repository.dart';

/// Transfer receipt photo viewer.
///
/// It shows local [bytes] before the sale is saved, or the stored [path] from
/// the private payment-proofs bucket after the sale is saved. Tap the photo to
/// open the full image. [onDelete] adds a Delete photo button (admin only).
class TransferPhotoView extends ConsumerWidget {
  const TransferPhotoView({super.key, this.bytes, this.path, this.onDelete});

  final Uint8List? bytes;
  final String? path;
  final VoidCallback? onDelete;

  void _openFull(BuildContext context, Widget image) {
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
                child: image,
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

  Widget _card(
    BuildContext context, {
    required Widget thumbnail,
    required Widget full,
  }) {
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
              constraints: const BoxConstraints(maxWidth: 460, maxHeight: 480),
              child: GestureDetector(
                onTap: () => _openFull(context, full),
                child: thumbnail,
              ),
            ),
            const SizedBox(height: 4),
            TextButton.icon(
              onPressed: () => _openFull(context, full),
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
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (bytes != null) {
      final image = Image.memory(
        bytes!,
        key: const Key('transfer_photo_image'),
        fit: BoxFit.contain,
      );
      return _card(context, thumbnail: image, full: Image.memory(bytes!));
    }
    final storedPath = path ?? '';
    if (storedPath.isEmpty) return const SizedBox.shrink();
    return FutureBuilder<String?>(
      future: ref.read(salesRepositoryProvider).paymentProofUrl(storedPath),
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
        Widget networkImage() => Image.network(
          url,
          key: const Key('transfer_photo_image'),
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) =>
              const Text('Could not load the transfer photo.'),
        );
        return _card(context, thumbnail: networkImage(), full: networkImage());
      },
    );
  }
}
