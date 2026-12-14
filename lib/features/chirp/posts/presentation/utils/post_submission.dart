import 'package:academia/features/chirp/posts/presentation/bloc/posts/feed_bloc.dart';

/// Dispatches [event] and resolves with the bloc's verdict: [PostCreated] or
/// [PostCreateError] (including a timeout).
Future<FeedState> submitPost(FeedBloc feedBloc, CreatePostEvent event) {
  feedBloc.add(event);
  return feedBloc.stream
      .firstWhere((state) => state is PostCreated || state is PostCreateError)
      .timeout(
        const Duration(seconds: 120),
        onTimeout: () => const FeedState.postCreateError(
          "Post submission timed out. Please try again.",
        ),
      );
}

/// Dispatches [event] and resolves with [PostEdited] or [PostEditError] for
/// that post.
///
/// There is deliberately no timeout here: Dio's own timeouts bound the
/// request, and giving up earlier would report a failure for an edit that
/// may still go through.
Future<FeedState> submitPostEdit(FeedBloc feedBloc, EditPostEvent event) {
  final postId = event.post.id;
  feedBloc.add(event);
  return _resultFor(
    feedBloc,
    (state) =>
        (state is PostEdited && state.post.id == postId) ||
        (state is PostEditError && state.postId == postId),
    onClosed: FeedState.postEditError(
      postId: postId,
      message: "The feed closed before the edit finished.",
    ),
  );
}

/// Dispatches [event] and resolves with [PostDeleted] or [PostDeleteError]
/// for that post. No timeout, for the same reason as [submitPostEdit].
Future<FeedState> submitPostDelete(FeedBloc feedBloc, DeletePostEvent event) {
  final postId = event.post.id;
  feedBloc.add(event);
  return _resultFor(
    feedBloc,
    (state) =>
        (state is PostDeleted && state.postId == postId) ||
        (state is PostDeleteError && state.postId == postId),
    onClosed: FeedState.postDeleteError(
      postId: postId,
      message: "The feed closed before the delete finished.",
    ),
  );
}

/// The first state from [feedBloc] matching [isResult], or [onClosed] if the
/// bloc closes first (firstWhere would otherwise throw, leaving the caller
/// stuck mid-save).
Future<FeedState> _resultFor(
  FeedBloc feedBloc,
  bool Function(FeedState state) isResult, {
  required FeedState onClosed,
}) async {
  try {
    return await feedBloc.stream.firstWhere(isResult);
  } on StateError {
    return onClosed;
  }
}
