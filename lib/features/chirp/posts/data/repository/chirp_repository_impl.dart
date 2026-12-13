import 'package:academia/core/core.dart';
import 'package:academia/features/features.dart';
import 'package:dartz/dartz.dart';
import 'package:dio/dio.dart';

class ChirpRepositoryImpl implements ChirpRepository {
  final ChirpRemoteDataSource remoteDataSource;
  final ChirpPostLocalDataSource localDataSource;
  final PollRemoteDataSource pollRemoteDataSource;

  ChirpRepositoryImpl({
    required this.remoteDataSource,
    required this.localDataSource,
    required this.pollRemoteDataSource,
  });

  @override
  Future<Either<Failure, PaginatedData<Post>>> getFeedPosts({
    required int page,
    required int pageSize,
  }) async {
    final postResult = await remoteDataSource.getPosts(
      page: page,
      pageSize: pageSize,
    );

    return await postResult.fold(
      (failure) async {
        final posts = await localDataSource.getCachedPosts();

        return posts.fold(
          (failure) {
            return left(failure);
          },
          (retrieved) {
            return right(
              PaginatedData(
                results: retrieved.map((e) => e.toEntity()).toList(),
                count: retrieved.length,
                next: null,
                previous: null,
              ),
            );
          },
        );
      },
      (posts) async {
        final postEntities = <Post>[];
        for (final postDto in posts.results) {
          final post = postDto.toData();
          await localDataSource.createOrUpdatePost(post);
          postEntities.add(post.toEntity());
        }
        return right(
          PaginatedData(
            results: postEntities,
            count: posts.count,
            next: posts.next,
            previous: posts.previous,
          ),
        );
      },
    );
  }

  @override
  /// First look through the cache then try the remote repo
  Future<Either<Failure, Post>> getPostDetails({required int postId}) async {
    final localRes = await localDataSource.getCachedPostByID(postId);

    return localRes.fold((failure) async {
      final result = await remoteDataSource.getPostDetails(postId: postId);
      return result.fold((failure) => left(failure), (postDto) async {
        final post = postDto.toData();
        await localDataSource.createOrUpdatePost(post);
        return right(post.toEntity());
      });
    }, (post) => right(post.toEntity()));
  }

  @override
  Future<void> markPostAsViewed({
    required int postId,
    required String viewerId,
  }) async {
    await remoteDataSource.markPostAsViewed(postId: postId, viewerId: viewerId);
  }

  @override
  Future<Either<Failure, Post>> createPost({
    required String title,
    required String authorId,
    required int communityId,
    required String content,
    PollDraft? poll,
  }) async {
    final result = await remoteDataSource.createPost(
      title: title,
      authorId: authorId,
      communityId: communityId,
      content: content,
      poll: poll,
    );
    return result.fold((failure) => left(failure), (createdDto) async {
      // The server echoes back the created poll, so `created` already carries
      // it — nothing extra to attach here.
      final created = createdDto.toData();
      await localDataSource.createOrUpdatePost(created);
      return right(created.toEntity());
    });
  }

  @override
  Future<Either<Failure, PaginatedData<Comment>>> getPostComments({
    required int postId,
    required int page,
    required int pageSize,
  }) async {
    final result = await remoteDataSource.getPostComments(
      postId: postId,
      page: page,
      pageSize: pageSize,
    );
    return result.fold(
      (failure) => left(failure),
      (comments) => right(
        PaginatedData(
          results: comments.results.map((e) => e.toEntity()).toList(),
          count: comments.count,
          next: comments.next,
          previous: comments.previous,
        ),
      ),
    );
  }

  @override
  Future<Either<Failure, Comment>> createComment({
    required int postId,
    required String authorId,
    required String content,
    int? parent,
  }) async {
    final result = await remoteDataSource.createComment(
      postId: postId,
      authorId: authorId,
      content: content,
      parent: parent,
    );
    return result.fold(
      (failure) => left(failure),
      (created) => right(created.toEntity()),
    );
  }

  @override
  Future<Either<Failure, Attachments>> createPostAttachment({
    required int postId,
    required MultipartFile file,
  }) async {
    final result = await remoteDataSource.createPostAttachment(
      postId: postId,
      file: file,
    );
    return result.fold(
      (failure) => left(failure),
      (attachment) => right(attachment.toEntity()),
    );
  }

  @override
  Future<Either<Failure, Unit>> deletePost({required int postId}) async {
    final result = await remoteDataSource.deletePost(postId: postId);
    return result.fold((failure) => left(failure), (res) async {
      await localDataSource.deleteCachedPost(postId);
      return right(res);
    });
  }

  @override
  Future<Either<Failure, Post>> editPost({
    required Post post,
    required String title,
    required String content,
    PollDraft? poll,
  }) async {
    final result = await remoteDataSource.editPost(
      postId: post.id,
      title: title,
      content: content,
      poll: poll,
    );
    return result.fold((failure) => left(failure), (edited) async {
      // Cache the server's copy: it is the freshest whole post (counts,
      // comments, poll), unlike [post], which may be the snapshot an edit
      // sheet opened with minutes ago.
      await localDataSource.createOrUpdatePost(edited.toData());
      // Return only what was edited on top of the caller's copy: the feed
      // merges it into its own list (whose counts and votes may be newer
      // still), and myVote isn't part of the post response at all. A poll
      // that was sent comes back rebuilt, so take it.
      return right(
        post.copyWith(
          title: edited.title,
          content: edited.content,
          updatedAt: edited.updatedAt,
          poll: poll != null ? edited.toEntity().poll : post.poll,
        ),
      );
    });
  }

  @override
  Future<Either<Failure, Unit>> deletePostComment({
    required int commentId,
  }) async {
    final result = await remoteDataSource.deletePostComment(
      commentId: commentId,
    );
    return result.fold((failure) => left(failure), (res) async {
      return right(res);
    });
  }

  @override
  Future<Either<Failure, PaginatedData<Post>>> getPostsFromCommunity({
    required int communityId,
    required int page,
    required int pageSize,
  }) async {
    final result = await remoteDataSource.getPostsFromCommunity(
      communityId: communityId,
      page: page,
      pageSize: pageSize,
    );
    return result.fold(
      (failure) => left(failure),
      (posts) => right(
        PaginatedData(
          results: posts.results.map((e) => e.toData().toEntity()).toList(),
          count: posts.count,
          next: posts.next,
          previous: posts.previous,
        ),
      ),
    );
  }

  @override
  Future<Either<Failure, Post>> toggleLike({
    required Post post,
    required int voteValue,
    required String voterId,
  }) async {
    final result = await remoteDataSource.toggleLike(
      postId: post.id,
      voteValue: voteValue,
      voterId: voterId,
    );
    return result.fold((failure) => left(failure), (data) {
      final newVote = (data['my_vote'] as int?) ?? voteValue;
      final oldVote = post.myVote;
      final int upvotesDelta = newVote - oldVote;
      final updatedPost = post.copyWith(
        upvotes: (data['upvotes'] as int?) ?? (post.upvotes + upvotesDelta),
        myVote: newVote,
      );
      // Best-effort local cache update
      localDataSource.createOrUpdatePost(updatedPost.toData());
      return right(updatedPost);
    });
  }

  @override
  Future<Either<Failure, int>> checkIsLiked({required int postId}) {
    return remoteDataSource.checkIsLiked(postId: postId);
  }

  @override
  Future<Either<Failure, Comment>> toggleCommentLike({
    required Comment comment,
    required int voteValue,
    required String voterId,
  }) async {
    final result = await remoteDataSource.toggleCommentLike(
      commentId: comment.id,
      voteValue: voteValue,
      voterId: voterId,
    );
    return result.fold((failure) => left(failure), (data) {
      final newVote = (data['my_vote'] as int?) ?? voteValue;
      final oldVote = comment.myVote;
      final int upvotesDelta = newVote - oldVote;
      final updatedComment = comment.copyWith(
        upvotes: (data['upvotes'] as int?) ?? (comment.upvotes + upvotesDelta),
        myVote: newVote,
      );
      return right(updatedComment);
    });
  }

  @override
  Future<Either<Failure, int>> checkIsCommentLiked({required int commentId}) {
    return remoteDataSource.checkIsCommentLiked(commentId: commentId);
  }

  Future<Either<Failure, Post>> _applyPollResult(
    Post post,
    Either<Failure, PollData> result,
  ) async {
    return result.fold((failure) => left(failure), (pollData) async {
      final updatedPost = post.copyWith(poll: pollData.toEntity());
      // Best-effort local cache update
      await localDataSource.createOrUpdatePost(updatedPost.toData());
      return right(updatedPost);
    });
  }

  @override
  Future<Either<Failure, Post>> voteOnPoll({
    required Post post,
    required List<int> optionIds,
    required String voterId,
  }) async {
    final poll = post.poll;
    if (poll == null) {
      return left(NetworkFailure(message: 'Post has no poll', error: 'poll'));
    }
    final result = await pollRemoteDataSource.vote(
      pollId: poll.id,
      voterId: voterId,
      optionIds: optionIds,
    );
    return _applyPollResult(post, result);
  }

  @override
  Future<Either<Failure, Post>> retractPollVote({
    required Post post,
    required String voterId,
  }) async {
    final poll = post.poll;
    if (poll == null) {
      return left(NetworkFailure(message: 'Post has no poll', error: 'poll'));
    }
    final result = await pollRemoteDataSource.retractVote(
      pollId: poll.id,
      voterId: voterId,
    );
    return _applyPollResult(post, result);
  }

  @override
  Future<Either<Failure, PaginatedData<PollVoter>>> getPollVoters({
    required int pollId,
    int? optionId,
    required int page,
    required int pageSize,
  }) async {
    final result = await pollRemoteDataSource.getVoters(
      pollId: pollId,
      optionId: optionId,
      page: page,
      pageSize: pageSize,
    );
    return result.fold(
      (failure) => left(failure),
      (voters) => right(
        PaginatedData(
          results: voters.results.map((e) => e.toEntity()).toList(),
          count: voters.count,
          next: voters.next,
          previous: voters.previous,
        ),
      ),
    );
  }
}
