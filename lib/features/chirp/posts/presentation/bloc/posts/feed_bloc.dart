import 'dart:async';

import 'package:academia/core/core.dart';
import 'package:academia/features/features.dart';
import 'package:dartz/dartz.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:logger/logger.dart';

import '../../services/post_attachment_uploader.dart';

export 'feed_state.dart';
export 'post_change_bus.dart';

part 'feed_event.dart';

class FeedBloc extends Bloc<FeedEvent, FeedState> {
  final GetFeedPostsUsecase getFeedPosts;
  final CreatePostUsecase createPost;
  final GetPostDetailUseCase getPostDetail;
  final MarkPostAsViewedUsecase markPostAsViewed;
  final CreatePostAttachmentUsecase createPostAttachment;
  final DeletePostUsecase deletePost;
  final EditPostUsecase editPost;
  final GetPostsFromCommunityUsecase getPostsFromCommunityUsecase;
  final LikePostUsecase likePost;
  final VoteOnPollUsecase voteOnPoll;
  final RetractPollVoteUsecase retractPollVote;
  final CheckPostLikedUsecase checkPostLiked;

  /// Shared with every other [FeedBloc], so an edit or delete made through
  /// one feed (e.g. a community's) also shows in the others (e.g. home).
  final PostChangeBus postChanges;
  late final StreamSubscription<PostChange> _postChangeSub;
  final Logger _logger = Logger();

  FeedBloc({
    required this.getFeedPosts,
    required this.createPost,
    required this.getPostDetail,
    required this.markPostAsViewed,
    required this.createPostAttachment,
    required this.deletePost,
    required this.editPost,
    required this.getPostsFromCommunityUsecase,
    required this.likePost,
    required this.voteOnPoll,
    required this.retractPollVote,
    required this.checkPostLiked,
    PostChangeBus? postChanges,
  }) : postChanges = postChanges ?? PostChangeBus(),
       super(FeedInitial()) {
    on<LoadPostsForCommunityEvent>(_onLoadPostsForCommunity);
    on<LoadFeedEvent>(_onLoadFeed);
    on<CreatePostEvent>(_onCreatePost);
    on<GetPostDetailEvent>(_onFetchPostDetail);
    on<MarkPostAsViewed>(_onMarkPostAsViewed);
    on<UpdatePostInFeed>(_onUpdatePostInFeed);
    on<ToggleLikePost>(_onToggleLikePost);
    on<VoteOnPollEvent>(_onVoteOnPoll);
    on<RetractPollVoteEvent>(_onRetractPollVote);
    on<CheckFeedLikeStatuses>(_onCheckFeedLikeStatuses);
    on<EditPostEvent>(_onEditPost);
    on<DeletePostEvent>(_onDeletePost);
    on<RemovePostFromFeed>(_onRemovePostFromFeed);
    on<ApplyPostEdit>(_onApplyPostEdit);

    // Includes this bloc's own changes; applying those again is a no-op.
    _postChangeSub = this.postChanges.changes.listen(
      (change) => add(switch (change) {
        PostContentEdited(:final post) => ApplyPostEdit(post),
        PostRemoved(:final postId) => RemovePostFromFeed(postId),
      }),
    );
  }

  @override
  Future<void> close() async {
    await _postChangeSub.cancel();
    return super.close();
  }

  Future<void> _onLoadFeed(LoadFeedEvent event, Emitter<FeedState> emit) =>
      _loadPage(
        page: event.page,
        pageSize: event.pageSize,
        fetch: (page) => getFeedPosts(page: page, pageSize: event.pageSize),
        emit: emit,
      );

  Future<void> _onLoadPostsForCommunity(
    LoadPostsForCommunityEvent event,
    Emitter<FeedState> emit,
  ) => _loadPage(
    page: event.page,
    pageSize: event.pageSize,
    fetch: (page) => getPostsFromCommunityUsecase(
      communityId: event.communityID,
      page: page,
      pageSize: event.pageSize,
    ),
    emit: emit,
  );

  /// Posts removed from the loaded list (deleted here or elsewhere) since
  /// the first page was loaded. The server pages by number, so each removal
  /// shifts one post from the next unloaded page back onto the last loaded
  /// one, where a plain "next page" fetch would never see it.
  int _removedSinceFirstPage = 0;

  /// Bumped by every first-page load; a load whose generation is no longer
  /// current was superseded (e.g. by pull-to-refresh) and its result dropped.
  int _loadGeneration = 0;

  /// Edits and deletes that arrived while the first page was loading, when
  /// there was no list to apply them to. Replayed onto the loaded page, in
  /// case the server answered from before they happened.
  final List<FeedState Function(FeedState feed)> _pendingWhileLoading = [];

  /// Posts removed since the first page loaded. A page fetched before a
  /// removal can still contain the post, so merged pages filter these out.
  final Set<int> _removedIds = {};

  /// True while a first-page load is in flight, whatever state is showing
  /// meanwhile (e.g. a deep-linked post loading on top of [FeedLoading]).
  bool _firstPageLoading = false;

  /// Set when a list change was only recorded because an in-progress state
  /// was up; that state's handler shows the list once it finishes.
  bool _feedChangedWhileBusy = false;

  Future<void> _loadPage({
    required int page,
    required int pageSize,
    required Future<Either<Failure, PaginatedData<Post>>> Function(int page)
    fetch,
    required Emitter<FeedState> emit,
  }) async {
    final generation = page == 1 ? ++_loadGeneration : _loadGeneration;
    if (page == 1) {
      _removedSinceFirstPage = 0;
      _pendingWhileLoading.clear();
      _removedIds.clear();
      _firstPageLoading = true;
      emit(FeedLoading());
    } else {
      final feed = _feed;
      if (feed == null) return; // Nothing loaded to page onto.
      emit(
        FeedPaginationLoading(
          existingPosts: _listedPosts(feed)!,
          hasMore: _hasMore(feed),
        ),
      );
    }

    // Re-fetch the page(s) the removed posts' successors shifted onto too;
    // duplicates are dropped when merging.
    final removed = page > 1 ? _removedSinceFirstPage : 0;
    final firstPage = removed == 0
        ? page
        : (page - (removed / pageSize).ceil()).clamp(1, page);
    PaginatedData<Post>? lastPage;
    final fetched = <Post>[];
    Failure? failure;
    for (var p = firstPage; p <= page; p++) {
      final result = await fetch(p);
      result.fold((f) => failure = f, (data) {
        fetched.addAll(data.results);
        lastPage = data;
      });
      if (failure != null) break;
    }
    if (generation != _loadGeneration) return;

    if (page == 1) {
      _firstPageLoading = false;
      if (failure != null) {
        _pendingWhileLoading.clear();
        emit(FeedError(message: failure!.message));
        return;
      }
      FeedState loaded = FeedLoaded(
        posts: fetched,
        next: lastPage!.next,
        previous: lastPage!.previous,
        count: lastPage!.count,
        hasMore: lastPage!.hasMore,
      );
      for (final change in _pendingWhileLoading) {
        loaded = change(loaded);
      }
      _pendingWhileLoading.clear();
      // Removals replayed onto a fresh first page don't shift later pages
      // relative to it: the server already paged without them.
      _removedSinceFirstPage = 0;
      emit(loaded);
      // Refresh like statuses after the initial page loads
      if (!isClosed) add(CheckFeedLikeStatuses());
      return;
    }

    // Build on the list as it is now, not as it was before the await: posts
    // may have been edited or deleted meanwhile.
    final feed = _feed;
    if (feed == null) return;
    final existing = _listedPosts(feed)!;
    if (failure != null) {
      emit(
        FeedPaginationError(
          existingPosts: existing,
          message: failure!.message,
          hasMore: _hasMore(feed),
        ),
      );
      return;
    }
    _removedSinceFirstPage = (_removedSinceFirstPage - removed).clamp(
      0,
      1 << 30,
    );
    final seen = {for (final post in existing) post.id, ..._removedIds};
    final data = lastPage!;
    emit(
      FeedLoaded(
        posts: [
          ...existing,
          for (final post in fetched)
            if (seen.add(post.id)) post,
        ],
        next: data.next,
        previous: data.previous,
        count: data.count,
        hasMore: data.hasMore,
      ),
    );
  }

  Future<void> _onCreatePost(
    CreatePostEvent event,
    Emitter<FeedState> emit,
  ) async {
    emit(PostCreating());

    final result = await createPost(
      title: event.title,
      authorId: event.authorId,
      communityId: event.communityId,
      content: event.content,
      poll: event.poll,
    );

    await result.fold(
      (failure) async {
        emit(PostCreateError(failure.message));
        _showFeedIfChangedWhileBusy(emit);
      },
      (post) async {
        _logger.i("Post created successfully: ${post.id}");
        _logger.i("Attachments to process: ${event.attachments.length}");

        final uploadedAttachments = await PostAttachmentUploader(
          createPostAttachment: createPostAttachment,
          deletePost: deletePost,
          logger: _logger,
        ).upload(post.id, event.attachments);
        if (uploadedAttachments == null) {
          emit(PostCreateError("Failed to upload attachments. Post deleted."));
          _showFeedIfChangedWhileBusy(emit);
          return;
        }

        // If everything succeeded, build an updated post with attachments
        final postWithAttachments = post.copyWith(
          attachments: uploadedAttachments,
        );

        // Emit updated post to UI, on top of the list as it is now (posts
        // may have been edited or deleted while this one was uploading).
        final feed = _feed;
        if (feed is FeedLoaded) {
          final updatedPosts = [postWithAttachments, ...feed.posts];
          emit(PostCreated(posts: updatedPosts));
          emit(feed.copyWith(posts: updatedPosts, count: feed.count + 1));
        } else if (feed != null) {
          // Paging (loading or failed): keep that state and its hasMore, so
          // the pending page merges onto a list that includes the new post.
          final updatedPosts = [postWithAttachments, ..._listedPosts(feed)!];
          emit(PostCreated(posts: updatedPosts));
          emit(_withPosts(feed, updatedPosts));
        } else {
          emit(PostCreated(posts: [postWithAttachments]));
          emit(
            FeedLoaded(
              posts: [postWithAttachments],
              next: null,
              previous: null,
              count: 1,
              hasMore: false,
            ),
          );
        }
      },
    );
  }

  Future<void> _onFetchPostDetail(
    GetPostDetailEvent event,
    Emitter<FeedState> emit,
  ) async {
    // If the post is already in the list (whatever is showing), use it
    final listed = _feed == null ? null : _listedPosts(_feed!);
    if (listed != null) {
      final existingPost = listed.firstWhere(
        (p) => p.id == event.postId,
        orElse: () => Post(
          id: 0,
          title: '',
          content: '',
          authorId: '',
          comments: [],
          community: Community(
            id: 0,
            name: '',
            visibility: '',
            guidelines: [],
            creatorId: '',
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
          ),
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
          upvotes: 0,
          downvotes: 0,
          commentCount: 0,
          viewsCount: 0,
        ),
      );

      if (existingPost.id != 0) {
        emit(PostDetailLoaded(post: existingPost));
        return;
      }
    }

    emit(PostDetailLoading());
    final result = await getPostDetail(postId: event.postId);

    result.fold(
      (failure) => emit(PostDetailError(message: failure.message)),
      (post) => emit(PostDetailLoaded(post: post)),
    );
    _showFeedIfChangedWhileBusy(emit);
  }

  Future<void> _onMarkPostAsViewed(
    MarkPostAsViewed event,
    Emitter<FeedState> emit,
  ) async {
    unawaited(markPostAsViewed(postId: event.postId, viewerId: event.viewerId));
  }

  Future<void> _onUpdatePostInFeed(
    UpdatePostInFeed event,
    Emitter<FeedState> emit,
  ) async {
    _updateFeed(emit, (feed) => _withPostReplaced(feed, event.updatedPost));
  }

  Future<void> _onToggleLikePost(
    ToggleLikePost event,
    Emitter<FeedState> emit,
  ) async {
    final result = await likePost(
      post: event.post,
      voteValue: event.voteValue,
      voterId: event.voterId,
    );

    result.fold(
      (failure) {
        _logger.e('Failed to cast vote: ${failure.message}');
        // The vote was only applied optimistically in the card's PostCubit,
        // never to the feed list, so there is nothing here to roll back.
        _emitResult(
          emit,
          PostLikeError(post: event.post, message: failure.message),
        );
      },
      (updatedPost) =>
          _updateFeed(emit, (feed) => _withPostReplaced(feed, updatedPost)),
    );
  }

  /// Monotonic per-post counter so that when several poll mutations for the
  /// same post are in flight (events run concurrently), only the response to
  /// the most recently dispatched one is applied. The server uses replace
  /// semantics, so the latest request always reflects the user's intent.
  final Map<int, int> _pollMutationSeq = {};

  int _nextPollSeq(int postId) =>
      _pollMutationSeq[postId] = (_pollMutationSeq[postId] ?? 0) + 1;

  bool _isLatestPollSeq(int postId, int seq) => _pollMutationSeq[postId] == seq;

  /// Shared success/failure handling for poll mutations.
  ///
  /// The feed list is never mutated optimistically (only the card's
  /// [PostCubit] is), so on failure we only need to signal the rollback via
  /// [PollVoteError] and then re-emit the state that was current so the feed
  /// doesn't get stuck on the error state.
  void _applyPollMutation(
    Emitter<FeedState> emit,
    Either<Failure, Post> result, {
    required Post originalPost,
  }) {
    result.fold(
      (failure) {
        _logger.e('Poll mutation failed: ${failure.message}');
        _emitResult(
          emit,
          PollVoteError(post: originalPost, message: failure.message),
        );
      },
      (updatedPost) =>
          _updateFeed(emit, (feed) => _withPostReplaced(feed, updatedPost)),
    );
  }

  Future<void> _onVoteOnPoll(
    VoteOnPollEvent event,
    Emitter<FeedState> emit,
  ) async {
    final seq = _nextPollSeq(event.post.id);
    final result = await voteOnPoll(
      post: event.post,
      optionIds: event.optionIds,
      voterId: event.voterId,
    );
    // A newer vote for this post superseded us; its response wins.
    if (!_isLatestPollSeq(event.post.id, seq)) return;
    _applyPollMutation(emit, result, originalPost: event.post);
  }

  Future<void> _onRetractPollVote(
    RetractPollVoteEvent event,
    Emitter<FeedState> emit,
  ) async {
    final seq = _nextPollSeq(event.post.id);
    final result = await retractPollVote(
      post: event.post,
      voterId: event.voterId,
    );
    if (!_isLatestPollSeq(event.post.id, seq)) return;
    _applyPollMutation(emit, result, originalPost: event.post);
  }

  Future<void> _onCheckFeedLikeStatuses(
    CheckFeedLikeStatuses event,
    Emitter<FeedState> emit,
  ) async {
    final feed = _feed;
    if (feed is! FeedLoaded) return;

    final votes = <int, int>{};
    for (final post in feed.posts) {
      final result = await checkPostLiked(postId: post.id);
      result.fold((_) {}, (voteValue) => votes[post.id] = voteValue);
    }
    if (isClosed || votes.isEmpty) return;

    // Apply to the list as it is now: the checks take a while, and posts may
    // have been edited, deleted or added meanwhile.
    _updateFeed(emit, (feed) {
      final posts = _listedPosts(feed)!;
      return _withPosts(feed, [
        for (final p in posts)
          if (votes[p.id] case final vote? when vote != p.myVote)
            p.copyWith(myVote: vote)
          else
            p,
      ]);
    });
  }

  /// The newest list-shaped state. One-off result states (PostCreating,
  /// PostEdited, ...) don't replace it; a reload clears it. Handlers that
  /// await build on this, so an edit or delete that lands meanwhile isn't
  /// overwritten by a list captured before the await.
  FeedState? _feed;

  @override
  void onChange(Change<FeedState> change) {
    super.onChange(change);
    final next = change.nextState;
    if (_listedPosts(next) != null) {
      _feed = next;
      _feedChangedWhileBusy = false;
    } else if (next is FeedInitial ||
        next is FeedLoading ||
        next is FeedError) {
      _feed = null;
    }
  }

  /// States whose handler is still running and will emit again when done
  /// (building on [_feed]); they stay up rather than being replaced by the
  /// list. Any other one-off state is finished and gives way to the list.
  bool _isInProgress(FeedState state) =>
      state is PostCreating || state is PostDetailLoading;

  /// Applies [update] to the feed list and shows it, unless an in-progress
  /// state is up, in which case it's only recorded for that handler to
  /// build on. With [replay], an update that finds no list because the
  /// first page is loading is applied to that page once it arrives.
  void _updateFeed(
    Emitter<FeedState> emit,
    FeedState Function(FeedState feed) update, {
    bool replay = false,
  }) {
    final feed = _feed;
    if (feed == null) {
      if (replay && _firstPageLoading) _pendingWhileLoading.add(update);
      return;
    }
    final updated = update(feed);
    if (identical(updated, feed) && identical(state, feed)) return;
    if (_isInProgress(state)) {
      _feed = updated;
      _feedChangedWhileBusy = true;
    } else {
      emit(updated);
    }
  }

  /// Called after an in-progress handler emits its final state: shows the
  /// list if it changed meanwhile and nothing else is still in progress.
  void _showFeedIfChangedWhileBusy(Emitter<FeedState> emit) {
    final feed = _feed;
    if (_feedChangedWhileBusy && feed != null && !_isInProgress(state)) {
      emit(feed);
    }
  }

  /// Emits the one-off [result] (for listeners such as submitPostEdit), then
  /// shows the feed list with [update] applied (see [_updateFeed]). Puts
  /// back what was showing if it's still in progress, or (without a list)
  /// a loading/initial/error screen; a finished one-off state such as
  /// [PostCreateError] isn't replayed, so its listeners don't fire twice.
  void _emitResult(
    Emitter<FeedState> emit,
    FeedState result, [
    FeedState Function(FeedState feed)? update,
  ]) {
    final before = state;
    emit(result);
    final restore =
        _isInProgress(before) ||
        (_feed == null &&
            (before is FeedInitial ||
                before is FeedLoading ||
                before is FeedError));
    if (restore) emit(before);
    _updateFeed(emit, update ?? (feed) => feed, replay: update != null);
  }

  bool _hasMore(FeedState state) => switch (state) {
    FeedLoaded(:final hasMore) => hasMore,
    FeedPaginationLoading(:final hasMore) => hasMore,
    FeedPaginationError(:final hasMore) => hasMore,
    _ => false,
  };

  /// [state] with the listed copy of [post] replaced by it.
  FeedState _withPostReplaced(FeedState state, Post post) {
    final posts = _listedPosts(state);
    if (posts == null || posts.every((p) => p.id != post.id)) return state;
    return _withPosts(state, [
      for (final p in posts) p.id == post.id ? post : p,
    ]);
  }

  /// Runs [call], turning a throw into a failure. submitPostEdit and
  /// submitPostDelete wait for a result state, so a handler that threw
  /// without emitting one would leave the sheet or dialog stuck saving.
  Future<Either<Failure, T>> _guard<T>(
    Future<Either<Failure, T>> Function() call,
    String action,
  ) async {
    try {
      return await call();
    } catch (e, stack) {
      _logger.e('Unexpected error $action', error: e, stackTrace: stack);
      return left(
        ServerFailure(
          message: 'Something went wrong while $action. Please try again.',
          error: e,
        ),
      );
    }
  }

  /// The post list carried by [state], or null when it isn't list-shaped.
  List<Post>? _listedPosts(FeedState state) => switch (state) {
    FeedLoaded(:final posts) => posts,
    FeedPaginationLoading(:final existingPosts) => existingPosts,
    FeedPaginationError(:final existingPosts) => existingPosts,
    _ => null,
  };

  /// [state] with its post list replaced by [posts]; other states unchanged.
  FeedState _withPosts(FeedState state, List<Post> posts) => switch (state) {
    FeedLoaded() => state.copyWith(posts: posts),
    FeedPaginationLoading() => state.copyWith(existingPosts: posts),
    FeedPaginationError() => state.copyWith(existingPosts: posts),
    _ => state,
  };

  Future<void> _onEditPost(EditPostEvent event, Emitter<FeedState> emit) async {
    final result = await _guard(
      () => editPost(
        post: event.post,
        title: event.title,
        content: event.content,
        poll: event.poll,
      ),
      'editing the post',
    );

    result.fold(
      (failure) {
        _logger.e('Failed to edit post ${event.post.id}: ${failure.message}');
        _emitResult(
          emit,
          PostEditError(postId: event.post.id, message: failure.message),
        );
      },
      (editedPost) {
        _emitResult(
          emit,
          PostEdited(post: editedPost),
          (feed) => _withEditApplied(feed, editedPost),
        );
        postChanges.publish(PostContentEdited(editedPost));
      },
    );
  }

  void _onApplyPostEdit(ApplyPostEdit event, Emitter<FeedState> emit) =>
      _updateFeed(
        emit,
        (feed) => _withEditApplied(feed, event.post),
        replay: true,
      );

  /// [state] with [editedPost]'s edits applied to its listed copy (see
  /// [PostEditMerge.withEditFrom]). Returns [state] itself when the post
  /// isn't listed.
  FeedState _withEditApplied(FeedState state, Post editedPost) {
    final posts = _listedPosts(state);
    if (posts == null || posts.every((p) => p.id != editedPost.id)) {
      return state;
    }
    return _withPosts(state, [
      for (final p in posts)
        if (p.id == editedPost.id) p.withEditFrom(editedPost) else p,
    ]);
  }

  Future<void> _onDeletePost(
    DeletePostEvent event,
    Emitter<FeedState> emit,
  ) async {
    final result = await _guard(
      () => deletePost(postId: event.post.id),
      'deleting the post',
    );

    result.fold(
      (failure) {
        _logger.e('Failed to delete post ${event.post.id}: ${failure.message}');
        _emitResult(
          emit,
          PostDeleteError(postId: event.post.id, message: failure.message),
        );
      },
      (_) {
        _emitResult(
          emit,
          PostDeleted(postId: event.post.id),
          (feed) => _withoutPost(feed, event.post.id),
        );
        postChanges.publish(PostRemoved(event.post.id));
      },
    );
  }

  void _onRemovePostFromFeed(
    RemovePostFromFeed event,
    Emitter<FeedState> emit,
  ) => _updateFeed(
    emit,
    (feed) => _withoutPost(feed, event.postId),
    replay: true,
  );

  /// [state] without the post [postId]. Returns [state] itself when the post
  /// isn't listed, so callers can skip a redundant emit. Counts the removal
  /// for the next page fetch (see [_removedSinceFirstPage]).
  FeedState _withoutPost(FeedState state, int postId) {
    final posts = _listedPosts(state);
    if (posts == null || posts.every((p) => p.id != postId)) return state;
    _removedSinceFirstPage++;
    _removedIds.add(postId);
    final remaining = posts.where((p) => p.id != postId).toList();
    if (state is FeedLoaded) {
      final count = state.count > 0 ? state.count - 1 : 0;
      return state.copyWith(posts: remaining, count: count);
    }
    return _withPosts(state, remaining);
  }
}
