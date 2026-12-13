import 'package:academia/features/chirp/posts/posts.dart';
import 'package:flutter/material.dart';

/// Opens [EditPostSheet] for [post]. Resolves with the edited post once it
/// is saved, or null if the user backed out.
Future<Post?> showEditPostSheet(
  BuildContext context, {
  required Post post,
  required FeedBloc feedBloc,
}) {
  return showModalBottomSheet<Post>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // Dragging a modal sheet closed bypasses the sheet's PopScope, which
    // would drop unsaved edits without asking, or close it mid-save. The
    // close button, back and a barrier tap all go through PopScope.
    enableDrag: false,
    builder: (_) => EditPostSheet(post: post, feedBloc: feedBloc),
  );
}

/// Asks the user to confirm, then deletes [post]. Resolves true once the
/// server has deleted it; false if the user cancelled or the delete failed
/// (the dialog shows the failure itself).
Future<bool> confirmAndDeletePost(
  BuildContext context, {
  required Post post,
  required FeedBloc feedBloc,
}) async {
  final deleted = await showDialog<bool>(
    context: context,
    builder: (_) => _DeletePostDialog(post: post, feedBloc: feedBloc),
  );
  return deleted ?? false;
}

class _DeletePostDialog extends StatefulWidget {
  const _DeletePostDialog({required this.post, required this.feedBloc});

  final Post post;
  final FeedBloc feedBloc;

  @override
  State<_DeletePostDialog> createState() => _DeletePostDialogState();
}

class _DeletePostDialogState extends State<_DeletePostDialog> {
  bool _isDeleting = false;
  String? _error;

  Future<void> _delete() async {
    setState(() {
      _isDeleting = true;
      _error = null;
    });

    final result = await submitPostDelete(
      widget.feedBloc,
      DeletePostEvent(post: widget.post),
    );

    if (!mounted) return;
    if (result is PostDeleted) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _isDeleting = false;
        _error = "Couldn't delete the post. Please try again.";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return PopScope(
      canPop: !_isDeleting,
      child: AlertDialog(
        title: const Text('Delete post?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'This removes the post along with its comments, votes and '
              'attachments. This can\'t be undone.',
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colorScheme.error),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _isDeleting
                ? null
                : () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _isDeleting ? null : _delete,
            style: FilledButton.styleFrom(
              backgroundColor: colorScheme.error,
              foregroundColor: colorScheme.onError,
            ),
            child: _isDeleting
                ? SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colorScheme.onError,
                    ),
                  )
                : const Text('Delete'),
          ),
        ],
      ),
    );
  }
}
