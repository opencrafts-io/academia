import 'package:core/config/flavor.dart';
import 'package:academia/core/core.dart';
import 'package:academia/core/network/network.dart';
import 'package:academia/features/chirp/posts/posts.dart';
import 'package:dartz/dartz.dart';
import 'package:dio/dio.dart';
import 'package:logger/logger.dart';

class ChirpRemoteDataSource with DioErrorHandler, ConnectivityChecker {
  final DioClient dioClient;
  final FlavorConfig flavor;
  late String servicePrefix;
  final Logger _logger = Logger();

  ChirpRemoteDataSource({required this.dioClient, required this.flavor}) {
    if (flavor.isProduction) {
      servicePrefix = "chirp";
    } else if (flavor.isStaging) {
      servicePrefix = 'qa-chirp';
    } else {
      servicePrefix = "dev-chirp";
    }
  }

  Future<Either<Failure, PaginatedData<PostApiDto>>> getPosts({
    required int page,
    required int pageSize,
  }) async {
    try {
      if (!await isConnectedToInternet()) {
        return handleNoConnection();
      }

      final res = await dioClient.dio.get(
        "/$servicePrefix/posts/feed/",
        queryParameters: {'page': page, 'page_size': pageSize},
      );

      if (res.statusCode != 200 || res.data['results'] is! List) {
        return Left(
          NetworkFailure(message: "Unexpected response", error: res.data),
        );
      }

      return Right(
        PaginatedData(
          results: (res.data['results'] as List)
              .map((json) => PostApiDto.fromJson(json))
              .toList(),
          count: res.data['count'],
          next: res.data['next'],
          previous: res.data['previous'],
        ),
      );
    } on DioException catch (e) {
      return handleDioError(e);
    } catch (e) {
      _logger.e("Error fetching posts: $e");
      return Left(
        ServerFailure(
          message: "An unexpected error occurred while getting posts",
          error: e,
        ),
      );
    }
  }

  Future<Either<Failure, PostApiDto>> getPostDetails({
    required int postId,
  }) async {
    try {
      if (!await isConnectedToInternet()) {
        return handleNoConnection();
      }

      final res = await dioClient.dio.get(
        '/$servicePrefix/posts/$postId/details/',
      );

      if (res.statusCode == 200) {
        final Map<String, dynamic> json = Map<String, dynamic>.from(res.data);
        return right(PostApiDto.fromJson(json));
      }

      return left(
        NetworkFailure(message: "Unexpected response", error: res.data),
      );
    } on DioException catch (e) {
      return handleDioError(e);
    } catch (e) {
      return left(
        ServerFailure(
          message: "An unexpected error occurred while getting post",
          error: e,
        ),
      );
    }
  }

  Future<void> markPostAsViewed({
    required int postId,
    required String viewerId,
  }) async {
    try {
      /// Safely ignore check  whether user is connected to the internet
      /// since this isnt important much .. used only for stats
      await dioClient.dio.post(
        '/$servicePrefix/posts/$postId/viewed/',
        data: {'post_id': postId, 'viewer_id': viewerId},
      );
      _logger.i("Successfully marked post $postId as viewed by $viewerId");
    } on DioException catch (e) {
      _logger.e("Failed to mark post as viewed: ${e.message}");
    } catch (e) {
      _logger.e("Unexpected error marking post as viewed: $e");
    }
  }

  Future<Either<Failure, PaginatedData<CommentApiDto>>> getPostComments({
    required int postId,
    required int page,
    required int pageSize,
  }) async {
    try {
      if (!await isConnectedToInternet()) {
        return handleNoConnection();
      }

      final res = await dioClient.dio.get(
        "/$servicePrefix/posts/$postId/comments/",
        queryParameters: {'page': page, 'page_size': pageSize},
      );

      if (res.statusCode != 200 || res.data['results'] is! List) {
        return Left(
          NetworkFailure(message: "Unexpected response", error: res.data),
        );
      }
      return Right(
        PaginatedData(
          results: (res.data['results'] as List)
              .map((json) => CommentApiDto.fromJson(json))
              .toList(),
          count: res.data['count'],
          next: res.data['next'],
          previous: res.data['previous'],
        ),
      );
    } on DioException catch (e) {
      return handleDioError(e);
    } catch (e) {
      _logger.e("Error fetching comments for post $postId: $e");
      return Left(
        ServerFailure(
          message: "An unexpected error occurred while getting comments",
          error: e,
        ),
      );
    }
  }

  Future<Either<Failure, PostApiDto>> createPost({
    required String title,
    required String authorId,
    required int communityId,
    required String content,
    PollDraft? poll,
  }) async {
    try {
      if (!await isConnectedToInternet()) {
        return handleNoConnection();
      }

      final Map<String, dynamic> formMap = {
        'title': title,
        'author_id': authorId,
        'community_id': communityId,
        'content': content,
        if (poll != null) 'poll': poll.toJson(),
      };

      final res = await dioClient.dio.post(
        '/$servicePrefix/posts/create/',
        queryParameters: {'community_id': communityId},
        data: formMap,
      );

      if (res.statusCode == 201) {
        final Map<String, dynamic> json = Map<String, dynamic>.from(res.data);
        return right(PostApiDto.fromJson(json));
      }

      return left(
        NetworkFailure(message: "Unexpected response", error: res.data),
      );
    } on DioException catch (e) {
      return handleDioError(e);
    } catch (e) {
      return left(
        ServerFailure(
          message: "An unexpected error occurred while creating post",
          error: e,
        ),
      );
    }
  }

  Future<Either<Failure, CommentApiDto>> createComment({
    required int postId,
    required String authorId,
    required String content,
    int? parent,
  }) async {
    try {
      if (!await isConnectedToInternet()) {
        return handleNoConnection();
      }

      final Map<String, dynamic> formMap = {
        'post': postId,
        'author_id': authorId,
        'content': content,
      };

      // Only include parent if it's not null
      if (parent != null) {
        formMap['parent'] = parent;
      }

      final res = await dioClient.dio.post(
        '/$servicePrefix/posts/$postId/comments/',
        data: formMap,
      );

      if (res.statusCode == 201) {
        final Map<String, dynamic> json = Map<String, dynamic>.from(res.data);
        return right(CommentApiDto.fromJson(json));
      }

      return left(
        NetworkFailure(message: "Unexpected response", error: res.data),
      );
    } on DioException catch (e) {
      return handleDioError(e);
    } catch (e) {
      return left(
        ServerFailure(
          message: "An unexpected error occurred while creating comment",
          error: e,
        ),
      );
    }
  }

  Future<Either<Failure, AttachmentApiDto>> createPostAttachment({
    required int postId,
    required MultipartFile file,
  }) async {
    try {
      if (!await isConnectedToInternet()) {
        return handleNoConnection();
      }

      final formData = FormData.fromMap({'post': postId, 'file': file});

      final res = await dioClient.dio.post(
        '/$servicePrefix/posts/attachment/create/',
        data: formData,
        options: Options(contentType: 'multipart/form-data'),
      );

      if (res.statusCode == 201) {
        final Map<String, dynamic> json = Map<String, dynamic>.from(res.data);
        return Right(AttachmentApiDto.fromJson(json));
      }

      return Left(
        NetworkFailure(
          message: "Unexpected response while creating attachment",
          error: res.data,
        ),
      );
    } on DioException catch (e) {
      return handleDioError(e);
    } catch (e) {
      return Left(
        ServerFailure(
          message: "An unexpected error occurred while creating attachment",
          error: e,
        ),
      );
    }
  }

  Future<Either<Failure, Unit>> deletePost({required int postId}) async {
    try {
      if (!await isConnectedToInternet()) {
        return handleNoConnection();
      }

      final res = await dioClient.dio.delete(
        '/$servicePrefix/posts/$postId/delete/',
      );

      if (res.statusCode == 204) {
        return const Right(unit);
      }

      return Left(
        NetworkFailure(
          message: "Unexpected response while deleting post",
          error: res.data,
        ),
      );
    } on DioException catch (e) {
      return handleDioError(e);
    } catch (e) {
      return Left(
        ServerFailure(
          message: "An unexpected error occurred while deleting post",
          error: e,
        ),
      );
    }
  }

  Future<Either<Failure, PostApiDto>> editPost({
    required int postId,
    required String title,
    required String content,
    PollDraft? poll,
  }) async {
    try {
      if (!await isConnectedToInternet()) {
        return await handleNoConnection();
      }

      final res = await dioClient.dio.patch(
        '/$servicePrefix/posts/$postId/edit/',
        data: {
          'title': title,
          'content': content,
          if (poll != null) 'poll': poll.toJson(),
        },
      );

      if (res.statusCode == 200) {
        final Map<String, dynamic> json = Map<String, dynamic>.from(res.data);
        return right(PostApiDto.fromJson(json));
      }

      return left(
        NetworkFailure(
          message: "Unexpected response while editing post",
          error: res.data,
        ),
      );
    } on DioException catch (e) {
      return handleDioError(e);
    } catch (e) {
      return left(
        ServerFailure(
          message: "An unexpected error occurred while editing post",
          error: e,
        ),
      );
    }
  }

  Future<Either<Failure, Unit>> deletePostComment({
    required int commentId,
  }) async {
    try {
      if (!await isConnectedToInternet()) {
        return handleNoConnection();
      }

      final res = await dioClient.dio.delete(
        '/$servicePrefix/posts/comments/$commentId/delete/',
      );

      if (res.statusCode == 204) {
        return const Right(unit);
      }

      return Left(
        NetworkFailure(
          message: "Unexpected response while deleting comment",
          error: res.data,
        ),
      );
    } on DioException catch (e) {
      return handleDioError(e);
    } catch (e) {
      return Left(
        ServerFailure(
          message: "An unexpected error occurred while deleting comment",
          error: e,
        ),
      );
    }
  }

  Future<Either<Failure, PaginatedData<PostApiDto>>> getPostsFromCommunity({
    required int communityId,
    required int page,
    required int pageSize,
  }) async {
    try {
      if (!await isConnectedToInternet()) {
        return handleNoConnection();
      }

      final res = await dioClient.dio.get(
        '/$servicePrefix/posts/from/$communityId/',
        queryParameters: {'page': page, 'page_size': pageSize},
      );

      if (res.statusCode == 200) {
        return right(
          PaginatedData(
            results: (res.data['results'] as List)
                .map((json) => PostApiDto.fromJson(json))
                .toList(),
            count: res.data['count'],
            next: res.data['next'],
            previous: res.data['previous'],
          ),
        );
      }

      return left(
        NetworkFailure(message: "Unexpected response", error: res.data),
      );
    } on DioException catch (e) {
      return handleDioError(e);
    } catch (e) {
      return left(
        ServerFailure(
          message:
              "An unexpected error occurred while fetching community posts",
          error: e,
        ),
      );
    }
  }

  // Checks the current authenticated user's vote on post
  Future<Either<Failure, int>> checkIsLiked({
    required int postId,
  }) async {
    try {
      if (!await isConnectedToInternet()) {
        return handleNoConnection();
      }

      final res = await dioClient.dio.get(
        '/$servicePrefix/posts/$postId/vote/',
        queryParameters: {'post_id': postId},
      );

      if (res.statusCode == 200) {
        final value = res.data['value'];
        return right((value as num?)?.toInt() ?? 0);
      }

      return left(
        NetworkFailure(message: 'Unexpected response', error: res.data),
      );
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) {
        // Not voted
        return right(0);
      }
      return handleDioError(e);
    } catch (e) {
      return left(
        ServerFailure(
          message: 'An unexpected error occurred while checking vote status',
          error: e,
        ),
      );
    }
  }

  // Submits a vote on a post.
  Future<Either<Failure, Map<String, dynamic>>> toggleLike({
    required int postId,
    required int voteValue,
    required String voterId,
  }) async {
    try {
      if (!await isConnectedToInternet()) {
        return handleNoConnection();
      }

      final bool isRetract = voteValue == 0;
      final endpoint = isRetract
          ? '/$servicePrefix/posts/$postId/vote/redact/'
          : '/$servicePrefix/posts/$postId/vote/';

      final body = {
        'voter_id': voterId,
        'post_id': postId,
        'value': isRetract ? -1 : voteValue,
      };

      final Response<dynamic> res;
      if (isRetract) {
        res = await dioClient.dio.delete(endpoint, data: body);
      } else {
        res = await dioClient.dio.post(endpoint, data: body);
      }

      if (res.statusCode == 200 ||
          res.statusCode == 201 ||
          res.statusCode == 204) {
        final data = res.data is Map<String, dynamic>
            ? res.data as Map<String, dynamic>
            : <String, dynamic>{};
        return right({
          'upvotes': data['upvotes'] ?? data['likes_count'],
          'my_vote': isRetract ? 0 : voteValue,
        });
      }

      return left(
        NetworkFailure(message: "Unexpected response", error: res.data),
      );
    } on DioException catch (e) {
      return handleDioError(e);
    } catch (e) {
      return left(
        ServerFailure(
          message: "An unexpected error occurred while casting vote",
          error: e,
        ),
      );
    }
  }

  // Checks the current authenticated user's vote on a comment
  Future<Either<Failure, int>> checkIsCommentLiked({
    required int commentId,
  }) async {
    try {
      if (!await isConnectedToInternet()) {
        return handleNoConnection();
      }

      final res = await dioClient.dio.get(
        '/$servicePrefix/posts/comments/$commentId/vote/',
        queryParameters: {'comment_id': commentId},
      );

      if (res.statusCode == 200) {
        final value = res.data['value'];
        return right((value as num?)?.toInt() ?? 0);
      }

      return left(
        NetworkFailure(message: 'Unexpected response', error: res.data),
      );
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) {
        // Not voted
        return right(0);
      }
      return handleDioError(e);
    } catch (e) {
      return left(
        ServerFailure(
          message:
              'An unexpected error occurred while checking comment vote status',
          error: e,
        ),
      );
    }
  }

  // Submits a vote on a comment.
  Future<Either<Failure, Map<String, dynamic>>> toggleCommentLike({
    required int commentId,
    required int voteValue,
    required String voterId,
  }) async {
    try {
      if (!await isConnectedToInternet()) {
        return handleNoConnection();
      }

      final bool isRetract = voteValue == 0;
      final endpoint = isRetract
          ? '/$servicePrefix/posts/comments/$commentId/vote/redact/'
          : '/$servicePrefix/posts/comments/$commentId/vote/';

      final body = {
        'voter_id': voterId,
        'comment_id': commentId,
        'value': isRetract ? -1 : voteValue,
      };

      final Response<dynamic> res;
      if (isRetract) {
        res = await dioClient.dio.delete(endpoint, data: body);
      } else {
        res = await dioClient.dio.post(endpoint, data: body);
      }

      if (res.statusCode == 200 ||
          res.statusCode == 201 ||
          res.statusCode == 204) {
        final data = res.data is Map<String, dynamic>
            ? res.data as Map<String, dynamic>
            : <String, dynamic>{};
        return right({
          'upvotes': data['upvotes'] ?? data['likes_count'],
          'my_vote': isRetract ? 0 : voteValue,
        });
      }

      return left(
        NetworkFailure(message: "Unexpected response", error: res.data),
      );
    } on DioException catch (e) {
      return handleDioError(e);
    } catch (e) {
      return left(
        ServerFailure(
          message: "An unexpected error occurred while casting comment vote",
          error: e,
        ),
      );
    }
  }
}
