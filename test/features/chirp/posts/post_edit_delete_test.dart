import 'dart:async';

import 'package:academia/core/core.dart';
import 'package:academia/database/database.dart' as db;
import 'package:academia/features/chirp/chirp.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

/// Repository double: edit/delete, plus a page-numbered feed over
/// [serverPosts] and like checks, are real.
class _FakeChirpRepository implements ChirpRepository {
  bool failNext = false;

  /// The server's feed, in order. Deletes remove from it.
  final List<Post> serverPosts = [];

  /// When set, feed pages and like checks wait for it (after the page has
  /// been read, like a request already answered by the server but not yet
  /// received).
  Completer<void>? pageGate;
  Completer<void>? likeGate;
  Completer<void>? editGate;
  Completer<void>? createGate;
  Completer<void>? detailGate;
  bool failCreate = false;
  bool throwOnEdit = false;
  final Map<int, int> likes = {};

  @override
  Future<Either<Failure, Post>> createPost({
    required String title,
    required String authorId,
    required int communityId,
    required String content,
    PollDraft? poll,
  }) async {
    await createGate?.future;
    if (failCreate) {
      return left(const ServerFailure(message: 'nope', error: 'nope'));
    }
    return right(_post(99, title: title, content: content));
  }

  @override
  Future<Either<Failure, Post>> getPostDetails({required int postId}) async {
    await detailGate?.future;
    return right(_post(postId));
  }

  @override
  Future<Either<Failure, PaginatedData<Post>>> getFeedPosts({
    required int page,
    required int pageSize,
  }) async {
    final start = (page - 1) * pageSize;
    final results = serverPosts.skip(start).take(pageSize).toList();
    final hasMore = start + pageSize < serverPosts.length;
    await pageGate?.future;
    return right(
      PaginatedData(
        results: results,
        count: serverPosts.length,
        next: hasMore ? 'page=${page + 1}' : null,
      ),
    );
  }

  @override
  Future<Either<Failure, int>> checkIsLiked({required int postId}) async {
    await likeGate?.future;
    final vote = likes[postId];
    return vote == null
        ? left(const ServerFailure(message: 'unknown', error: 'unknown'))
        : right(vote);
  }

  final List<({int postId, String title, String content, PollDraft? poll})>
  edits = [];
  final List<int> deletes = [];

  @override
  Future<Either<Failure, Post>> editPost({
    required Post post,
    required String title,
    required String content,
    PollDraft? poll,
  }) async {
    edits.add((postId: post.id, title: title, content: content, poll: poll));
    await editGate?.future;
    if (throwOnEdit) throw const FormatException('bad response');
    if (failNext) {
      failNext = false;
      return left(const ServerFailure(message: 'boom', error: 'boom'));
    }
    return right(
      post.copyWith(
        title: title,
        content: content,
        // Like the server: a sent poll comes back with fresh option ids.
        poll: poll == null ? post.poll : _pollFrom(post.poll!, poll),
      ),
    );
  }

  @override
  Future<Either<Failure, Unit>> deletePost({required int postId}) async {
    deletes.add(postId);
    if (failNext) {
      failNext = false;
      return left(const ServerFailure(message: 'boom', error: 'boom'));
    }
    serverPosts.removeWhere((p) => p.id == postId);
    return right(unit);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// Remote double for the repository test: echoes the edit back the way the
/// server does, i.e. without any per-user state.
class _FakeRemote implements ChirpRemoteDataSource {
  PostApiDto? response;
  ({int postId, String title, String content, PollDraft? poll})? lastEdit;

  @override
  Future<Either<Failure, PostApiDto>> editPost({
    required int postId,
    required String title,
    required String content,
    PollDraft? poll,
  }) async {
    lastEdit = (postId: postId, title: title, content: content, poll: poll);
    return right(response!);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _FakeLocal implements ChirpPostLocalDataSource {
  final List<db.Post> cached = [];

  @override
  Future<Either<Failure, db.Post>> createOrUpdatePost(db.Post post) async {
    cached.add(post);
    return right(post);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _UnusedPollRemote implements PollRemoteDataSource {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

FeedBloc _feedBloc(ChirpRepository repo, {PostChangeBus? bus}) => FeedBloc(
  getFeedPosts: GetFeedPostsUsecase(repo),
  createPost: CreatePostUsecase(chirpRepository: repo),
  getPostDetail: GetPostDetailUseCase(repository: repo),
  markPostAsViewed: MarkPostAsViewedUsecase(repository: repo),
  createPostAttachment: CreatePostAttachmentUsecase(repository: repo),
  deletePost: DeletePostUsecase(repository: repo),
  editPost: EditPostUsecase(repository: repo),
  getPostsFromCommunityUsecase: GetPostsFromCommunityUsecase(repository: repo),
  likePost: LikePostUsecase(chirpRepository: repo),
  voteOnPoll: VoteOnPollUsecase(chirpRepository: repo),
  retractPollVote: RetractPollVoteUsecase(chirpRepository: repo),
  checkPostLiked: CheckPostLikedUsecase(chirpRepository: repo),
  postChanges: bus,
);

final _community = Community(
  id: 1,
  name: 'general',
  visibility: 'public',
  guidelines: const [],
  creatorId: 'x',
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

Post _post(
  int id, {
  String title = 'Original title',
  String content = 'Original body',
  int myVote = 0,
  Poll? poll,
}) => Post(
  id: id,
  community: _community,
  authorId: 'me',
  title: title,
  content: content,
  upvotes: 3,
  downvotes: 0,
  myVote: myVote,
  viewsCount: 0,
  commentCount: 0,
  poll: poll,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

const _unvotedPoll = Poll(
  id: 1,
  postId: 1,
  question: 'Which unit?',
  options: [
    PollOption(id: 1, text: 'A', position: 0),
    PollOption(id: 2, text: 'B', position: 1),
  ],
);

/// [draft] as the server would save it onto [poll]: new option ids, no votes.
Poll _pollFrom(Poll poll, PollDraft draft) => Poll(
  id: poll.id,
  postId: poll.postId,
  question: draft.question,
  allowsMultiple: draft.allowsMultiple,
  isAnonymous: draft.isAnonymous,
  endsAt: draft.endsAt,
  options: [
    for (var i = 0; i < draft.options.length; i++)
      PollOption(id: 100 + i, text: draft.options[i], position: i),
  ],
);

/// Seeds [bloc] with a loaded feed of [posts] (via the public event API).
Future<void> _seed(FeedBloc bloc, List<Post> posts) async {
  bloc.emit(FeedState.loaded(posts: posts, count: posts.length));
  await Future<void>.delayed(Duration.zero);
}

void main() {
  group('FeedBloc edit', () {
    test('success emits PostEdited, then the feed with the new text', () async {
      final repo = _FakeChirpRepository();
      final bloc = _feedBloc(repo);
      // The feed's copy has a vote the edit request didn't carry.
      await _seed(bloc, [_post(1, myVote: 1), _post(2)]);

      final states = <FeedState>[];
      final sub = bloc.stream.listen(states.add);
      bloc.add(EditPostEvent(post: _post(1), title: 'New', content: 'Body'));
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();

      expect(states.first, isA<PostEdited>());
      final loaded = states.last as FeedLoaded;
      expect(loaded.posts.first.title, 'New');
      expect(loaded.posts.first.content, 'Body');
      expect(loaded.posts.first.myVote, 1, reason: 'keeps feed vote state');
      expect(loaded.posts[1], _post(2));
      expect(repo.edits.single.postId, 1);
      await bloc.close();
    });

    test('failure emits PostEditError and restores the feed', () async {
      final repo = _FakeChirpRepository()..failNext = true;
      final bloc = _feedBloc(repo);
      await _seed(bloc, [_post(1)]);
      final before = bloc.state;

      final states = <FeedState>[];
      final sub = bloc.stream.listen(states.add);
      bloc.add(EditPostEvent(post: _post(1), title: 'New', content: ''));
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();

      expect(states.first, isA<PostEditError>());
      expect(bloc.state, before);
      await bloc.close();
    });

    test('submitPostEdit resolves only for its own post', () async {
      final bloc = _feedBloc(_FakeChirpRepository());
      await _seed(bloc, [_post(1), _post(2)]);

      final result = await submitPostEdit(
        bloc,
        EditPostEvent(post: _post(2), title: 'Two', content: ''),
      );

      expect(result, isA<PostEdited>());
      expect((result as PostEdited).post.id, 2);
      await bloc.close();
    });
  });

  group('FeedBloc delete', () {
    test('success emits PostDeleted, then the feed without it', () async {
      final repo = _FakeChirpRepository();
      final bloc = _feedBloc(repo);
      await _seed(bloc, [_post(1), _post(2)]);

      final result = await submitPostDelete(
        bloc,
        DeletePostEvent(post: _post(1)),
      );
      await Future<void>.delayed(Duration.zero);

      expect(result, isA<PostDeleted>());
      final loaded = bloc.state as FeedLoaded;
      expect(loaded.posts.map((p) => p.id), [2]);
      expect(loaded.count, 1);
      expect(repo.deletes, [1]);
      await bloc.close();
    });

    test('failure emits PostDeleteError and keeps the post', () async {
      final repo = _FakeChirpRepository()..failNext = true;
      final bloc = _feedBloc(repo);
      await _seed(bloc, [_post(1)]);

      final result = await submitPostDelete(
        bloc,
        DeletePostEvent(post: _post(1)),
      );
      await Future<void>.delayed(Duration.zero);

      expect(result, isA<PostDeleteError>());
      expect((bloc.state as FeedLoaded).posts.single.id, 1);
      await bloc.close();
    });

    test(
      'RemovePostFromFeed drops the post, and ignores unknown ids',
      () async {
        final bloc = _feedBloc(_FakeChirpRepository());
        await _seed(bloc, [_post(1), _post(2)]);

        bloc.add(RemovePostFromFeed(99));
        await Future<void>.delayed(Duration.zero);
        expect((bloc.state as FeedLoaded).posts.length, 2);

        bloc.add(RemovePostFromFeed(1));
        await Future<void>.delayed(Duration.zero);
        expect((bloc.state as FeedLoaded).posts.map((p) => p.id), [2]);
        await bloc.close();
      },
    );
  });

  group('FeedBloc list consistency', () {
    late _FakeChirpRepository repo;
    late FeedBloc bloc;

    setUp(() {
      repo = _FakeChirpRepository()
        ..serverPosts.addAll([for (var i = 1; i <= 6; i++) _post(i)]);
      bloc = _feedBloc(repo);
    });

    tearDown(() => bloc.close());

    List<int> ids() =>
        (bloc.state as FeedLoaded).posts.map((p) => p.id).toList();

    Future<void> load(int page) async {
      bloc.add(LoadFeedEvent(page: page, pageSize: 2));
      await bloc.stream.firstWhere(
        (s) => s is FeedLoaded || s is FeedPaginationError,
      );
      await Future<void>.delayed(Duration.zero);
    }

    test('deleting a post does not make the next page skip one', () async {
      await load(1);
      await load(2);
      expect(ids(), [1, 2, 3, 4]);

      await submitPostDelete(bloc, DeletePostEvent(post: _post(3)));
      expect(ids(), [1, 2, 4]);

      // Post 5 slid back onto page 2; page 3 alone would only return 6.
      await load(3);
      expect(ids(), [1, 2, 4, 5, 6]);
    });

    test('a delete during a page load is not undone by the page', () async {
      await load(1);
      repo.pageGate = Completer<void>();
      bloc.add(LoadFeedEvent(page: 2, pageSize: 2));
      await Future<void>.delayed(Duration.zero);

      await submitPostDelete(bloc, DeletePostEvent(post: _post(1)));
      repo.pageGate!.complete();
      await bloc.stream.firstWhere((s) => s is FeedLoaded);

      expect(ids(), [2, 3, 4]);
    });

    test('an edit during the like-status check is kept', () async {
      repo
        ..likeGate = Completer<void>()
        ..likes[1] = 1;
      await load(1);

      await submitPostEdit(
        bloc,
        EditPostEvent(post: _post(1), title: 'Edited', content: 'Body'),
      );
      repo.likeGate!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      final post = (bloc.state as FeedLoaded).posts.first;
      expect(post.title, 'Edited');
      expect(post.myVote, 1);
    });

    test('an edit while a post is being created survives the create', () async {
      await load(1);
      repo.createGate = Completer<void>();
      final created = submitPost(
        bloc,
        CreatePostEvent(
          title: 'New',
          authorId: 'me',
          communityId: 1,
          content: '',
        ),
      );
      await bloc.stream.firstWhere((s) => s is PostCreating);

      expect(
        await submitPostEdit(
          bloc,
          EditPostEvent(post: _post(2), title: 'Edited', content: 'Body'),
        ),
        isA<PostEdited>(),
      );
      expect(bloc.state, isA<PostCreating>(), reason: 'create still running');

      repo.createGate!.complete();
      expect(await created, isA<PostCreated>());
      await Future<void>.delayed(Duration.zero);
      expect(ids(), [99, 1, 2]);
      expect((bloc.state as FeedLoaded).posts[2].title, 'Edited');
    });

    test('UpdatePostInFeed applies while the next page is loading', () async {
      await load(1);
      repo.pageGate = Completer<void>();
      bloc.add(LoadFeedEvent(page: 2, pageSize: 2));
      await bloc.stream.firstWhere((s) => s is FeedPaginationLoading);

      bloc.add(UpdatePostInFeed(_post(1, myVote: 1)));
      final next = await bloc.stream.first;
      expect((next as FeedPaginationLoading).existingPosts.first.myVote, 1);
      repo.pageGate!.complete();
    });

    test(
      'a result after a failed create shows the list, not the old error',
      () async {
        await load(1);
        bloc.emit(const FeedState.postCreateError('Upload failed'));

        final states = <FeedState>[];
        final sub = bloc.stream.listen(states.add);
        await submitPostDelete(bloc, DeletePostEvent(post: _post(1)));
        await Future<void>.delayed(Duration.zero);
        await sub.cancel();

        expect(states.whereType<PostCreateError>(), isEmpty);
        expect(ids(), [2]);
      },
    );

    test('a page that lands after a refresh is dropped', () async {
      await load(1);
      await load(2);
      repo.pageGate = Completer<void>();
      final stalePage = repo.pageGate!;
      bloc.add(LoadFeedEvent(page: 3, pageSize: 2));
      await Future<void>.delayed(Duration.zero);

      repo.pageGate = null;
      await load(1);
      stalePage.complete();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(ids(), [1, 2]);
    });

    test('a delete from another feed during a reload is replayed', () async {
      final bus = PostChangeBus();
      await bloc.close();
      bloc = _feedBloc(repo, bus: bus);
      repo.pageGate = Completer<void>();
      bloc.add(LoadFeedEvent(page: 1, pageSize: 2));
      await bloc.stream.firstWhere((s) => s is FeedLoading);

      // The server answered from before the delete.
      bus.publish(const PostRemoved(1));
      await Future<void>.delayed(Duration.zero);
      repo.pageGate!.complete();
      await bloc.stream.firstWhere((s) => s is FeedLoaded);

      expect(ids(), [2]);
    });

    test('a post deleted while its page is re-fetched stays deleted', () async {
      await load(1);
      await load(2);
      await submitPostDelete(bloc, DeletePostEvent(post: _post(3)));

      // Page 3 re-fetches page 2 first; hold that response, which was
      // served with post 4 still in it.
      repo.pageGate = Completer<void>();
      final gate = repo.pageGate!;
      bloc.add(LoadFeedEvent(page: 3, pageSize: 2));
      await Future<void>.delayed(Duration.zero);
      repo.pageGate = null;
      await submitPostDelete(bloc, DeletePostEvent(post: _post(4)));
      gate.complete();
      await bloc.stream.firstWhere((s) => s is FeedLoaded);

      expect(ids(), isNot(contains(4)));
    });

    test(
      'a change during a failed create shows once the create ends',
      () async {
        await load(1);
        repo
          ..createGate = Completer<void>()
          ..failCreate = true;
        final created = submitPost(
          bloc,
          CreatePostEvent(
            title: 'New',
            authorId: 'me',
            communityId: 1,
            content: '',
          ),
        );
        await bloc.stream.firstWhere((s) => s is PostCreating);

        bloc.add(RemovePostFromFeed(1));
        await Future<void>.delayed(Duration.zero);
        expect(bloc.state, isA<PostCreating>());

        repo.createGate!.complete();
        expect(await created, isA<PostCreateError>());
        await Future<void>.delayed(Duration.zero);
        expect(ids(), [2]);
      },
    );

    test('an edit that throws still resolves, as an error', () async {
      await load(1);
      repo.throwOnEdit = true;

      final result = await submitPostEdit(
        bloc,
        EditPostEvent(post: _post(1), title: 'Edited', content: ''),
      );

      expect(result, isA<PostEditError>());
      expect(ids(), [1, 2]);
    });

    test('submitPostEdit resolves with an error if the bloc closes', () async {
      await load(1);
      repo.editGate = Completer<void>();
      final result = submitPostEdit(
        bloc,
        EditPostEvent(post: _post(1), title: 'Edited', content: ''),
      );
      await Future<void>.delayed(Duration.zero);
      await bloc.close();

      expect(await result, isA<PostEditError>());
      repo.editGate!.complete();
    });

    test(
      'a failed vote with no list loaded does not replay the old error',
      () async {
        bloc.emit(const FeedState.postCreateError('Upload failed'));

        final states = <FeedState>[];
        final sub = bloc.stream.listen(states.add);
        await submitPostDelete(bloc, DeletePostEvent(post: _post(1)));
        await Future<void>.delayed(Duration.zero);
        await sub.cancel();

        expect(states.whereType<PostCreateError>(), isEmpty);
      },
    );

    test(
      'a delete during a reload is replayed even under a post load',
      () async {
        final bus = PostChangeBus();
        await bloc.close();
        bloc = _feedBloc(repo, bus: bus);
        repo
          ..pageGate = Completer<void>()
          ..detailGate = Completer<void>();
        bloc.add(LoadFeedEvent(page: 1, pageSize: 2));
        await bloc.stream.firstWhere((s) => s is FeedLoading);
        bloc.add(GetPostDetailEvent(postId: 5));
        await bloc.stream.firstWhere((s) => s is PostDetailLoading);

        bus.publish(const PostRemoved(1));
        await Future<void>.delayed(Duration.zero);
        repo.pageGate!.complete();
        final loaded = await bloc.stream.firstWhere((s) => s is FeedLoaded);
        repo.detailGate!.complete();

        expect((loaded as FeedLoaded).posts.map((p) => p.id), [2]);
      },
    );

    test('opening a listed post mid-pagination uses the listed copy', () async {
      await load(1);
      repo
        ..pageGate = Completer<void>()
        ..detailGate = Completer<void>();
      bloc.add(LoadFeedEvent(page: 2, pageSize: 2));
      await bloc.stream.firstWhere((s) => s is FeedPaginationLoading);

      bloc.add(GetPostDetailEvent(postId: 1));
      final next = await bloc.stream.first;
      expect(next, isA<PostDetailLoaded>(), reason: 'no network fetch');
      repo.pageGate!.complete();
    });

    test('a post created mid-pagination keeps the page load going', () async {
      await load(1);
      repo.pageGate = Completer<void>();
      bloc.add(LoadFeedEvent(page: 2, pageSize: 2));
      await bloc.stream.firstWhere((s) => s is FeedPaginationLoading);

      expect(
        await submitPost(
          bloc,
          CreatePostEvent(
            title: 'New',
            authorId: 'me',
            communityId: 1,
            content: '',
          ),
        ),
        isA<PostCreated>(),
      );
      await Future<void>.delayed(Duration.zero);
      final paging = bloc.state as FeedPaginationLoading;
      expect(paging.existingPosts.map((p) => p.id), [99, 1, 2]);
      expect(paging.hasMore, isTrue);

      repo.pageGate!.complete();
      await bloc.stream.firstWhere((s) => s is FeedLoaded);
      expect(ids(), [99, 1, 2, 3, 4]);
      expect((bloc.state as FeedLoaded).count, 6);
    });
  });

  group('PostChangeBus', () {
    // e.g. a community feed (where the user acts) and the home feed.
    late PostChangeBus bus;
    late FeedBloc community;
    late FeedBloc home;

    setUp(() async {
      bus = PostChangeBus();
      final repo = _FakeChirpRepository();
      community = _feedBloc(repo, bus: bus);
      home = _feedBloc(repo, bus: bus);
      await _seed(community, [_post(1)]);
      await _seed(home, [_post(1, myVote: 1), _post(2)]);
    });

    tearDown(() async {
      await community.close();
      await home.close();
    });

    test('an edit in one feed updates the other feeds', () async {
      await submitPostEdit(
        community,
        EditPostEvent(post: _post(1), title: 'Edited', content: 'Body'),
      );
      await Future<void>.delayed(Duration.zero);

      final homePost = (home.state as FeedLoaded).posts.first;
      expect(homePost.title, 'Edited');
      expect(homePost.content, 'Body');
      expect(homePost.myVote, 1, reason: "keeps home's own vote state");
      expect((community.state as FeedLoaded).posts.single.title, 'Edited');
    });

    test('a poll edit replaces the poll in the other feeds', () async {
      await _seed(home, [_post(1, poll: _unvotedPoll)]);
      await submitPostEdit(
        community,
        EditPostEvent(
          post: _post(1, poll: _unvotedPoll),
          title: 'Original title',
          content: 'Original body',
          poll: const PollDraft(
            question: 'Which unit now?',
            options: ['C', 'D'],
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      final poll = (home.state as FeedLoaded).posts.single.poll!;
      expect(poll.question, 'Which unit now?');
      expect(poll.sortedOptions.map((o) => o.text), ['C', 'D']);
    });

    test(
      'a delete in one feed removes the post from the other feeds',
      () async {
        await submitPostDelete(community, DeletePostEvent(post: _post(1)));
        await Future<void>.delayed(Duration.zero);

        expect((home.state as FeedLoaded).posts.map((p) => p.id), [2]);
        expect((community.state as FeedLoaded).posts, isEmpty);
      },
    );

    test('a failed edit is not broadcast', () async {
      final failing = _FakeChirpRepository()..failNext = true;
      final other = _feedBloc(failing, bus: bus);
      await _seed(other, [_post(1)]);

      await submitPostEdit(
        other,
        EditPostEvent(post: _post(1), title: 'Nope', content: ''),
      );
      await Future<void>.delayed(Duration.zero);

      expect((home.state as FeedLoaded).posts.first.title, 'Original title');
      await other.close();
    });
  });

  test(
    'repository editPost applies server text, keeps per-user state',
    () async {
      final remote = _FakeRemote();
      final local = _FakeLocal();
      final repo = ChirpRepositoryImpl(
        remoteDataSource: remote,
        localDataSource: local,
        pollRemoteDataSource: _UnusedPollRemote(),
      );
      final original = _post(5, myVote: -1);
      final editedAt = DateTime(2026, 11, 22, 10);
      remote.response = PostApiDto.fromJson({
        'id': 5,
        'community': {
          'id': 1,
          'name': 'general',
          'visibility': 'public',
          'creator_id': 'x',
          'created_at': '2026-01-01T00:00:00Z',
          'updated_at': '2026-01-01T00:00:00Z',
        },
        'author_id': 'me',
        'title': 'Server title',
        'content': 'Server body',
        'upvotes': 9,
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': editedAt.toUtc().toIso8601String(),
      });

      final result = await repo.editPost(
        post: original,
        title: 'Server title',
        content: 'Server body',
      );

      final edited = result.getOrElse(() => throw 'expected success');
      expect(edited.title, 'Server title');
      expect(edited.content, 'Server body');
      expect(edited.myVote, -1);
      expect(edited.updatedAt.isAtSameMomentAs(editedAt), isTrue);
      expect(remote.lastEdit?.postId, 5);
      expect(local.cached.single.title, 'Server title');
      // The cache gets the server's fresh counts, not the caller's snapshot;
      // the returned post keeps the caller's (the feed merges only the edit).
      expect(local.cached.single.upvotes, 9);
      expect(edited.upvotes, 3);
    },
  );

  group('withEditFrom', () {
    final voted = _unvotedPoll.copyWith(
      totalVotes: 1,
      myVotes: const [1],
      options: const [
        PollOption(id: 1, text: 'A', position: 0, voteCount: 1),
        PollOption(id: 2, text: 'B', position: 1),
      ],
    );

    test('a text-only edit keeps this copy\'s poll votes', () {
      final mine = _post(1, poll: voted, myVote: 1);
      // The editing copy was taken before the vote landed.
      final edited = _post(1, title: 'New', poll: _unvotedPoll);

      final merged = mine.withEditFrom(edited);
      expect(merged.title, 'New');
      expect(merged.myVote, 1);
      expect(merged.poll, voted);
    });

    test('a replaced poll is taken from the edit', () {
      final replaced = _pollFrom(
        _unvotedPoll,
        const PollDraft(question: 'Which unit?', options: ['A', 'B', 'C']),
      );
      final merged = _post(
        1,
        poll: _unvotedPoll,
      ).withEditFrom(_post(1, poll: replaced));
      expect(merged.poll, replaced);
    });

    test('a settings-only poll change is taken from the edit', () {
      final replaced = _unvotedPoll.copyWith(allowsMultiple: true);
      final merged = _post(
        1,
        poll: _unvotedPoll,
      ).withEditFrom(_post(1, poll: replaced));
      expect(merged.poll?.allowsMultiple, isTrue);
    });
  });

  test('repository editPost sends the poll and takes the saved one', () async {
    final remote = _FakeRemote();
    final repo = ChirpRepositoryImpl(
      remoteDataSource: remote,
      localDataSource: _FakeLocal(),
      pollRemoteDataSource: _UnusedPollRemote(),
    );
    remote.response = PostApiDto.fromJson({
      'id': 1,
      'community': {
        'id': 1,
        'name': 'general',
        'visibility': 'public',
        'creator_id': 'x',
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-01T00:00:00Z',
      },
      'author_id': 'me',
      'title': 'Original title',
      'content': 'Original body',
      'poll': {
        'id': 1,
        'post': 1,
        'question': 'Which unit now?',
        'allows_multiple': true,
        'is_anonymous': false,
        'ends_at': null,
        'total_votes': 0,
        'my_votes': <int>[],
        'options': [
          {'id': 7, 'text': 'C', 'position': 0, 'vote_count': 0},
          {'id': 8, 'text': 'D', 'position': 1, 'vote_count': 0},
        ],
      },
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': '2026-01-02T00:00:00Z',
    });
    const draft = PollDraft(
      question: 'Which unit now?',
      options: ['C', 'D'],
      allowsMultiple: true,
    );

    final result = await repo.editPost(
      post: _post(1, poll: _unvotedPoll),
      title: 'Original title',
      content: 'Original body',
      poll: draft,
    );

    expect(remote.lastEdit?.poll, draft);
    final poll = result.getOrElse(() => throw 'expected success').poll!;
    expect(poll.question, 'Which unit now?');
    expect(poll.allowsMultiple, isTrue);
    expect(poll.sortedOptions.map((o) => o.id), [7, 8]);
  });

  group('PostActionRow', () {
    Future<(FeedBloc, PostCubit)> pumpRow(
      WidgetTester tester, {
      required bool syncFromFeed,
    }) async {
      final bloc = _feedBloc(_FakeChirpRepository());
      addTearDown(bloc.close);
      bloc.emit(FeedState.loaded(posts: [_post(1)], count: 1));
      final cubit = PostCubit(_post(1));
      addTearDown(cubit.close);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MultiBlocProvider(
              providers: [
                BlocProvider.value(value: bloc),
                BlocProvider.value(value: cubit),
              ],
              child: PostActionRow(syncFromFeed: syncFromFeed),
            ),
          ),
        ),
      );
      return (bloc, cubit);
    }

    testWidgets('on the detail screen, a feed change keeps local counts', (
      tester,
    ) async {
      final (bloc, cubit) = await pumpRow(tester, syncFromFeed: false);
      cubit.incrementCommentCount();
      bloc.emit(FeedState.loaded(posts: [_post(1, title: 'Edited')], count: 1));
      await tester.pump();

      expect(cubit.state.commentCount, 1);
      expect(find.text('1'), findsOneWidget);
    });

    testWidgets('on a feed card, a newer feed copy is synced', (tester) async {
      final (bloc, cubit) = await pumpRow(tester, syncFromFeed: true);
      bloc.emit(FeedState.loaded(posts: [_post(1, myVote: 1)], count: 1));
      await tester.pump();

      expect(cubit.state.myVote, 1);
    });
  });

  group('EditPostSheet', () {
    Future<_FakeChirpRepository> pumpSheet(
      WidgetTester tester,
      Post post,
      ValueSetter<Post?> onResult,
    ) async {
      final repo = _FakeChirpRepository();
      final bloc = _feedBloc(repo);
      // Closing inside the fake-async test body never completes; tear down
      // in real async instead.
      addTearDown(bloc.close);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async => onResult(
                  await showEditPostSheet(context, post: post, feedBloc: bloc),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return repo;
    }

    FilledButton saveButton(WidgetTester tester) =>
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'));

    testWidgets('Save is disabled until something changes, then saves', (
      tester,
    ) async {
      Post? result;
      await pumpSheet(tester, _post(1), (p) => result = p);

      expect(find.text('Original title'), findsOneWidget);
      expect(saveButton(tester).onPressed, isNull);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Original body'),
        'Updated body',
      );
      await tester.pump();
      expect(saveButton(tester).onPressed, isNotNull);

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(result?.content, 'Updated body');
      expect(result?.title, 'Original title');
      expect(find.byType(EditPostSheet), findsNothing);
    });

    testWidgets('a poll post hides its question-title and keeps it on save', (
      tester,
    ) async {
      // Voted on, so the poll itself is locked and not shown for editing.
      final poll = _unvotedPoll.copyWith(totalVotes: 2);
      Post? result;
      await pumpSheet(
        tester,
        _post(1, title: 'Which unit?', content: '', poll: poll),
        (p) => result = p,
      );

      expect(find.text('Which unit?'), findsNothing);
      expect(find.text('Title (optional)'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Body text (optional)'),
        'Context for the poll',
      );
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(result?.title, 'Which unit?');
      expect(result?.content, 'Context for the poll');
      expect(
        find.text(
          "The poll can't be changed now that people have voted on it.",
        ),
        findsNothing,
        reason: 'sheet closed',
      );
    });

    testWidgets('a voted poll is locked, with a note saying why', (
      tester,
    ) async {
      await pumpSheet(
        tester,
        _post(1, poll: _unvotedPoll.copyWith(totalVotes: 2)),
        (_) {},
      );

      expect(find.byType(PollDraftPreview), findsNothing);
      expect(
        find.text(
          "The poll can't be changed now that people have voted on it.",
        ),
        findsOneWidget,
      );
    });

    testWidgets('an ended poll is locked even with no votes', (tester) async {
      await pumpSheet(
        tester,
        _post(
          1,
          poll: _unvotedPoll.copyWith(
            endsAt: DateTime.now().subtract(const Duration(days: 1)),
          ),
        ),
        (_) {},
      );

      expect(find.byType(PollDraftPreview), findsNothing);
      expect(
        find.text("The poll can't be changed now that it has ended."),
        findsOneWidget,
      );
    });

    testWidgets('an unvoted poll can be edited and is sent on save', (
      tester,
    ) async {
      Post? result;
      final repo = await pumpSheet(
        tester,
        _post(1, title: 'Which unit?', content: '', poll: _unvotedPoll),
        (p) => result = p,
      );

      expect(find.byType(PollDraftPreview), findsOneWidget);
      expect(find.byTooltip('Remove poll'), findsNothing);
      expect(saveButton(tester).onPressed, isNull);

      await tester.tap(find.byTooltip('Edit poll'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Which unit?'),
        'Which unit now?',
      );
      await tester.ensureVisible(find.text('Save poll'));
      await tester.tap(find.text('Save poll'));
      await tester.pumpAndSettle();

      expect(find.byType(CreatePollSheet), findsNothing);
      expect(saveButton(tester).onPressed, isNotNull);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      final edit = repo.edits.single;
      expect(edit.poll?.question, 'Which unit now?');
      expect(edit.poll?.options, ['A', 'B']);
      // An empty title on a poll post follows the (new) question.
      expect(edit.title, 'Which unit now?');
      expect(result?.poll?.question, 'Which unit now?');
    });

    testWidgets('a text-only save does not send the poll', (tester) async {
      final repo = await pumpSheet(
        tester,
        _post(1, poll: _unvotedPoll),
        (_) {},
      );

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Original body'),
        'Updated body',
      );
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(repo.edits.single.poll, isNull);
    });

    testWidgets('a text-only post needs a title or body', (tester) async {
      await pumpSheet(tester, _post(1, content: ''), (_) {});

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Original title'),
        '',
      );
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(find.text('Add a title'), findsOneWidget);
      expect(find.byType(EditPostSheet), findsOneWidget);
    });
  });
}
