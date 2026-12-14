import 'package:academia/config/config.dart';
import 'package:academia/features/chirp/chirp.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:profile/profile.dart';
import 'package:share_plus/share_plus.dart';

/// The post detail screen's collapsing top bar: back (returning the
/// possibly-updated post so the feed can sync it), share, and jump-to-
/// community, plus edit/delete for the post's author. Tonal filled icon buttons give the actions the same bold
/// shape/color language as the composer's send button instead of the
/// feed's plain icon buttons - this screen is a step deeper, so its
/// primary actions read as a little more emphasized.
class PostDetailAppBar extends StatelessWidget {
  const PostDetailAppBar({super.key, required this.post});

  final Post post;

  Future<XFile?> _downloadAttachment(String url) async {
    try {
      final tempDir = await getTemporaryDirectory();
      final fileName = url.split('/').last.split('?').first;
      final filePath = '${tempDir.path}/$fileName';
      await Dio().download(
        url,
        filePath,
        options: Options(responseType: ResponseType.bytes),
      );
      return XFile(filePath);
    } catch (_) {
      return null;
    }
  }

  Future<void> _share(BuildContext context) async {
    final url =
        'https://academia.opencrafts.io${PostDetailRoute(postId: post.id).location}';
    final box = context.findRenderObject() as RenderBox?;
    final sharePositionOrigin = box != null
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    final text =
        '${post.title}\n\n'
        'Join the discussion on Academia\n'
        '$url';

    final imageAttachment = post.attachments
        .where((a) => a.attachmentType.toLowerCase() == 'image')
        .firstOrNull;

    if (imageAttachment != null) {
      final xfile = await _downloadAttachment(imageAttachment.file);
      if (xfile != null) {
        await Share.shareXFiles(
          [xfile],
          text: text,
          sharePositionOrigin: sharePositionOrigin,
        );
        return;
      }
    }

    Share.share(text, sharePositionOrigin: sharePositionOrigin);
  }

  void _handleBack(BuildContext context) {
    final updatedPost = context.read<PostCubit>().state;
    if (context.canPop()) {
      Navigator.pop(context, updatedPost);
    } else {
      context.go(HomeRoute().location);
    }
  }

  bool _isOwnPost(BuildContext context) {
    final profileState = context.watch<ProfileBloc>().state;
    return profileState is ProfileLoadedState &&
        profileState.profile.id == post.authorId;
  }

  void _showOwnerOptions(BuildContext context) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        final colorScheme = Theme.of(sheetContext).colorScheme;
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SheetActionTile(
                icon: Icons.edit_rounded,
                label: 'Edit post',
                containerColor: colorScheme.secondaryContainer,
                onContainerColor: colorScheme.onSecondaryContainer,
                onTap: () {
                  Navigator.pop(sheetContext);
                  _editPost(context);
                },
              ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 4, horizontal: 16),
                child: Divider(height: 1),
              ),
              SheetActionTile(
                icon: Icons.delete_rounded,
                label: 'Delete post',
                containerColor: colorScheme.errorContainer,
                onContainerColor: colorScheme.onErrorContainer,
                textColor: colorScheme.error,
                onTap: () {
                  Navigator.pop(sheetContext);
                  _deletePost(context);
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _editPost(BuildContext context) async {
    final postCubit = context.read<PostCubit>();
    final messenger = ScaffoldMessenger.of(context);
    final edited = await showEditPostSheet(
      context,
      post: postCubit.state,
      feedBloc: context.read<FeedBloc>(),
    );
    if (edited == null) return;
    // The cubit may hold newer votes than [edited]; keep those.
    postCubit.updatePost(postCubit.state.withEditFrom(edited));
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('Post updated'),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Future<void> _deletePost(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final deleted = await confirmAndDeletePost(
      context,
      post: post,
      feedBloc: context.read<FeedBloc>(),
    );
    if (!deleted || !context.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('Post deleted'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    // Every feed has already dropped the post (see PostChangeBus).
    if (context.canPop()) {
      Navigator.pop(context);
    } else {
      context.go(HomeRoute().location);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SliverAppBar(
      floating: true,
      pinned: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      leading: IconButton.filledTonal(
        icon: const Icon(Icons.arrow_back_rounded),
        onPressed: () => _handleBack(context),
      ),
      actions: [
        // `context` here must resolve to a RenderBox for
        // `sharePositionOrigin` (the iOS share sheet's popover anchor).
        // SliverAppBar.actions sits inside the sliver's own subtree, so
        // PostDetailAppBar's own build context - whose nearest descendant
        // render object is the sliver header itself - won't do; wrap in a
        // Builder to get the icon button's own (box-based) context instead.
        Builder(
          builder: (context) => IconButton.filledTonal(
            icon: const Icon(Icons.share_outlined),
            tooltip: 'Share post',
            onPressed: () => _share(context),
          ),
        ),
        const SizedBox(width: 4),
        IconButton.filledTonal(
          icon: const Icon(Icons.groups_rounded),
          tooltip: 'Open community',
          onPressed: () {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text("Opening Community"),
                behavior: SnackBarBehavior.floating,
              ),
            );
            CommunitiesRoute(communityId: post.community.id).push(context);
          },
        ),
        if (_isOwnPost(context)) ...[
          const SizedBox(width: 4),
          IconButton.filledTonal(
            icon: const Icon(Icons.more_vert_rounded),
            tooltip: 'Post options',
            onPressed: () => _showOwnerOptions(context),
          ),
        ],
        const SizedBox(width: 8),
      ],
    );
  }
}
