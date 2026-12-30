import 'package:material_ui/material_ui.dart';

/// Three-dot menu shown only on admin screens. Every record card or row has
/// Edit and Delete here. The server also checks that the caller is an admin.
class RecordMenuButton extends StatelessWidget {
  const RecordMenuButton({
    super.key,
    required this.onEdit,
    required this.onDelete,
    this.menuKey,
    this.tooltip = 'More actions',
  });

  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final Key? menuKey;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      key: menuKey,
      tooltip: tooltip,
      icon: const Icon(Icons.more_vert),
      onSelected: (value) {
        if (value == 'edit') {
          onEdit();
        } else if (value == 'delete') {
          onDelete();
        }
      },
      itemBuilder: (_) => const [
        PopupMenuItem<String>(
          value: 'edit',
          child: Row(
            children: [
              Icon(Icons.edit_outlined, size: 18),
              SizedBox(width: 8),
              Text('Edit'),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'delete',
          child: Row(
            children: [
              Icon(Icons.delete_outline, size: 18, color: Colors.red),
              SizedBox(width: 8),
              Text('Delete', style: TextStyle(color: Colors.red)),
            ],
          ),
        ),
      ],
    );
  }
}

/// Asks for a short reason before a delete. Delete is a soft delete: the
/// record leaves lists and totals but stays in History and can be restored.
Future<String?> showDeleteReasonDialog(
  BuildContext context, {
  required String title,
  required String message,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _DeleteReasonDialog(title: title, message: message),
  );
}

class _DeleteReasonDialog extends StatefulWidget {
  const _DeleteReasonDialog({required this.title, required this.message});

  final String title;
  final String message;

  @override
  State<_DeleteReasonDialog> createState() => _DeleteReasonDialogState();
}

class _DeleteReasonDialogState extends State<_DeleteReasonDialog> {
  final TextEditingController _controller = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _confirm() {
    final text = _controller.text.trim();
    if (text.length < 3) {
      setState(() => _errorText = 'Write a reason with 3 characters or more.');
      return;
    }
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.message),
            const SizedBox(height: 8),
            const Text(
              'The record leaves lists and totals. It stays in History and '
              'can be restored.',
              style: TextStyle(fontSize: 13, color: Colors.black54),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('delete_reason_field'),
              controller: _controller,
              autofocus: true,
              maxLines: 2,
              maxLength: 300,
              decoration: InputDecoration(
                labelText: 'Reason for delete',
                errorText: _errorText,
              ),
              onSubmitted: (_) => _confirm(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('delete_reason_confirm'),
          style: FilledButton.styleFrom(backgroundColor: Colors.red),
          onPressed: _confirm,
          child: const Text('Delete'),
        ),
      ],
    );
  }
}
