import 'package:flutter/material.dart';

/// Asks before deleting, then runs [onDelete]. The dialog stays open while it
/// works and shows any failure, so nothing fails silently. Returns true once
/// the item is deleted.
Future<bool> showDeleteDialog(
  BuildContext context, {
  required String title,
  required String message,
  required Future<void> Function() onDelete,
}) async {
  final deleted = await showDialog<bool>(
    context: context,
    builder: (_) =>
        _DeleteDialog(title: title, message: message, onDelete: onDelete),
  );
  return deleted ?? false;
}

class _DeleteDialog extends StatefulWidget {
  final String title;
  final String message;
  final Future<void> Function() onDelete;

  const _DeleteDialog({
    required this.title,
    required this.message,
    required this.onDelete,
  });

  @override
  State<_DeleteDialog> createState() => _DeleteDialogState();
}

class _DeleteDialogState extends State<_DeleteDialog> {
  bool _deleting = false;
  String? _error;

  Future<void> _delete() async {
    setState(() {
      _deleting = true;
      _error = null;
    });
    try {
      await widget.onDelete();
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _deleting = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    const red = Color(0xFFEF4444);
    return PopScope(
      canPop: !_deleting,
      child: AlertDialog(
        title: Text(widget.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.message),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text("Couldn't delete: $_error",
                  style: const TextStyle(color: red, fontSize: 13)),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _deleting ? null : () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _deleting ? null : _delete,
            style: FilledButton.styleFrom(backgroundColor: red),
            child: Text(_deleting
                ? 'Deleting…'
                : _error == null
                    ? 'Delete'
                    : 'Try again'),
          ),
        ],
      ),
    );
  }
}
