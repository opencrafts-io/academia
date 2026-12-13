import 'dart:async';

import 'package:academia/features/chirp/posts/domain/domain.dart';

/// A change the current user made to one of their posts.
sealed class PostChange {
  const PostChange();
}

/// The post's text and/or poll were edited; [post] carries the result.
class PostContentEdited extends PostChange {
  const PostContentEdited(this.post);

  final Post post;
}

/// The post was deleted.
class PostRemoved extends PostChange {
  const PostRemoved(this.postId);

  final int postId;
}

extension PostEditMerge on Post {
  /// This post with the author's edits from [edited] applied: its text, and
  /// its poll if the edit replaced the poll. Keeps this copy's own per-user
  /// state (votes), which may have moved on while the edit was in flight.
  Post withEditFrom(Post edited) {
    final editedPoll = edited.poll;
    final pollReplaced =
        editedPoll != null &&
        (poll == null || !poll!.hasSameDefinitionAs(editedPoll));
    return copyWith(
      title: edited.title,
      content: edited.content,
      updatedAt: edited.updatedAt,
      poll: pollReplaced ? editedPoll : poll,
    );
  }
}

/// App-wide channel for [PostChange]s, so every [FeedBloc] (the home feed
/// and any community feed) reflects an edit or delete made through any one
/// of them. Registered as a singleton.
class PostChangeBus {
  final _controller = StreamController<PostChange>.broadcast();

  Stream<PostChange> get changes => _controller.stream;

  void publish(PostChange change) => _controller.add(change);
}
