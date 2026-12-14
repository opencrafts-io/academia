import 'package:academia/core/core.dart';
import 'package:academia/features/chirp/posts/posts.dart';
import 'package:dartz/dartz.dart';

/// Edits the title and content of the current user's own [Post], and its
/// poll while nobody has voted on it. The community and attachments stay as
/// created.
class EditPostUsecase {
  final ChirpRepository repository;

  EditPostUsecase({required this.repository});

  Future<Either<Failure, Post>> call({
    required Post post,
    required String title,
    required String content,
    PollDraft? poll,
  }) {
    return repository.editPost(
      post: post,
      title: title,
      content: content,
      poll: poll,
    );
  }
}
