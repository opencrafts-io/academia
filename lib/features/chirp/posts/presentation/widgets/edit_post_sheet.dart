import 'dart:async';

import 'package:academia/features/chirp/posts/posts.dart';
import 'package:flutter/material.dart';

/// Edits the title and body of the current user's own post, and its poll
/// while nobody has voted on it.
///
/// The community and attachments are fixed once a post exists. Pops with the
/// edited [Post] once the server has saved it.
///
/// [feedBloc] is passed in rather than read from context because the sheet
/// is its own route, above any feed-scoped (e.g. community) [FeedBloc].
class EditPostSheet extends StatefulWidget {
  const EditPostSheet({super.key, required this.post, required this.feedBloc});

  final Post post;
  final FeedBloc feedBloc;

  @override
  State<EditPostSheet> createState() => _EditPostSheetState();
}

class _EditPostSheetState extends State<EditPostSheet> {
  late final TextEditingController _titleController;
  late final TextEditingController _contentController;
  final _formKey = GlobalKey<FormState>();

  bool _isSaving = false;
  bool _showErrors = false;
  String? _error;

  /// The poll's replacement, once the user has edited it; null until then.
  PollDraft? _pollDraft;

  Post get _post => widget.post;
  bool get _hasPoll => _post.poll != null;

  /// A poll can be rebuilt until its first vote, while it's still open. The
  /// server re-checks the votes, since someone may vote while the sheet is
  /// open. An ended poll stays ended: editing would mean picking a new end
  /// time, quietly reopening it.
  bool get _canEditPoll =>
      _hasPoll && _post.poll!.totalVotes == 0 && !_post.poll!.isClosed;

  PollDraft get _shownPollDraft =>
      _pollDraft ?? PollDraft.fromPoll(_post.poll!);

  bool get _pollChanged =>
      _pollDraft != null && _pollDraft != PollDraft.fromPoll(_post.poll!);

  /// A poll-only post is titled by its poll question, which cards hide; the
  /// field starts empty for those so the question isn't shown as a title.
  String get _initialTitle => _post.showsTitle ? _post.title : '';

  /// The title that would be saved. Mirrors the composer: an empty title on
  /// a poll post falls back to the (possibly edited) poll question.
  String get _titleToSave {
    final title = _titleController.text.trim();
    return title.isEmpty && _hasPoll ? _shownPollDraft.question : title;
  }

  String get _contentToSave => _contentController.text.trim();

  bool get _isDirty =>
      _titleToSave != _post.title.trim() ||
      _contentToSave != _post.content.trim() ||
      _pollChanged;

  bool get _canSave => !_isSaving && _isDirty;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: _initialTitle)
      ..addListener(_rebuild);
    _contentController = TextEditingController(text: _post.content)
      ..addListener(_rebuild);
  }

  @override
  void dispose() {
    _titleController.dispose();
    _contentController.dispose();
    super.dispose();
  }

  void _rebuild() => setState(() {});

  Future<void> _save() async {
    if (!_canSave) return;
    FocusScope.of(context).unfocus();

    if (!_formKey.currentState!.validate()) {
      setState(() => _showErrors = true);
      return;
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });

    final sentPoll = _pollChanged;
    final result = await submitPostEdit(
      widget.feedBloc,
      EditPostEvent(
        post: _post,
        title: _titleToSave,
        content: _contentToSave,
        poll: sentPoll ? _pollDraft : null,
      ),
    );

    if (!mounted) return;

    if (result is PostEdited) {
      Navigator.of(context).pop(result.post);
    } else {
      setState(() {
        _isSaving = false;
        _error = sentPoll
            ? "Couldn't save your changes. If someone has voted on the poll "
                  "since you opened this, it can no longer be changed."
            : "Couldn't save your changes. Please try again.";
      });
    }
  }

  Future<void> _editPoll() async {
    if (_isSaving) return;
    final draft = await showCreatePollSheet(context, initial: _shownPollDraft);
    if (draft == null || !mounted) return;
    setState(() => _pollDraft = draft);
  }

  /// What can't be changed here, or null when everything shown is editable.
  String? get _lockedNote {
    final pollLock = !_hasPoll || _canEditPoll
        ? null
        : _post.poll!.isClosed
        ? "it has ended"
        : "people have voted on it";
    final hasAttachments = _post.attachments.isNotEmpty;
    if (pollLock != null && hasAttachments) {
      return "Attachments can't be changed after posting, and the poll "
          "can't be changed now that $pollLock.";
    }
    if (pollLock != null) {
      return "The poll can't be changed now that $pollLock.";
    }
    if (hasAttachments) return "Attachments can't be changed after posting.";
    return null;
  }

  Future<void> _confirmDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Discard changes?"),
        content: const Text("Your edits to this post won't be saved."),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("Keep editing"),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text("Discard"),
          ),
        ],
      ),
    );
    if ((discard ?? false) && mounted) Navigator.of(context).pop();
  }

  String? _validateTitle(String? input) {
    final text = input?.trim() ?? '';
    if (text.isEmpty) {
      // A poll, an attachment or body text is enough to carry the post.
      if (_hasPoll || _post.attachments.isNotEmpty) return null;
      if (_contentToSave.isNotEmpty) return null;
      return "Add a title";
    }
    if (text.length < 3) return "Titles need at least 3 characters";
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final titleOptional =
        _hasPoll || _post.attachments.isNotEmpty || _contentToSave.isNotEmpty;
    final lockedNote = _lockedNote;

    return PopScope(
      canPop: !_isDirty && !_isSaving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_isSaving) unawaited(_confirmDiscard());
      },
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 12, 0),
              child: Row(
                children: [
                  CloseButton(
                    onPressed: _isSaving
                        ? null
                        : () => Navigator.maybePop(context),
                  ),
                  const SizedBox(width: 4),
                  Text("Edit post", style: textTheme.titleLarge),
                  const Spacer(),
                  FilledButton(
                    onPressed: _canSave ? _save : null,
                    child: _isSaving
                        ? SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colorScheme.onPrimary,
                            ),
                          )
                        : const Text("Save"),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                child: Form(
                  key: _formKey,
                  autovalidateMode: _showErrors
                      ? AutovalidateMode.always
                      : AutovalidateMode.disabled,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'a/${_post.community.name}',
                        style: textTheme.labelLarge?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextFormField(
                        controller: _titleController,
                        enabled: !_isSaving,
                        textCapitalization: TextCapitalization.sentences,
                        maxLength: 250,
                        maxLines: null,
                        style: textTheme.titleLarge,
                        buildCounter: _nearLimitCounter,
                        validator: _validateTitle,
                        decoration: InputDecoration(
                          hintText: titleOptional ? "Title (optional)" : "Title",
                          hintStyle: textTheme.titleLarge?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                          border: InputBorder.none,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 8,
                          ),
                        ),
                      ),
                      TextFormField(
                        controller: _contentController,
                        enabled: !_isSaving,
                        autofocus: true,
                        maxLines: null,
                        minLines: 4,
                        textCapitalization: TextCapitalization.sentences,
                        style: textTheme.bodyLarge,
                        decoration: const InputDecoration(
                          hintText: "Body text (optional)",
                          border: InputBorder.none,
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(vertical: 8),
                        ),
                      ),
                      if (_canEditPoll) ...[
                        const SizedBox(height: 8),
                        PollDraftPreview(
                          draft: _shownPollDraft,
                          onEdit: _editPoll,
                        ),
                      ],
                      if (lockedNote != null) ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Icon(
                              Icons.info_outline_rounded,
                              size: 16,
                              color: colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                lockedNote,
                                style: textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Text(
                  _error!,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.error,
                  ),
                ),
              ),
            SizedBox(height: MediaQuery.viewPaddingOf(context).bottom),
          ],
        ),
      ),
    );
  }
}

/// Character counters are noise until the user gets close to the limit.
Widget? _nearLimitCounter(
  BuildContext context, {
  required int currentLength,
  required bool isFocused,
  required int? maxLength,
}) {
  if (maxLength == null || currentLength < maxLength * 0.8) return null;
  return Text('$currentLength/$maxLength');
}
