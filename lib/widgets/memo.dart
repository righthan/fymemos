import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:fymemos/data/services/api/api_client.dart';
import 'package:fymemos/mark/ast/node.dart';
import 'package:fymemos/model/resources.dart';
import 'package:fymemos/pages/memoedit/memo_edit_vm.dart';
import 'package:fymemos/pages/memolist/memo_list_vm.dart';
import 'package:fymemos/provider.dart';
import 'package:fymemos/utils/l10n.dart';
import 'package:fymemos/widgets/memo_content.dart';
import 'package:fymemos/widgets/related_memo.dart';
import 'package:go_router/go_router.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../model/memos.dart';

class MemoResourceCard extends StatelessWidget {
  const MemoResourceCard({
    required this.resources,
    required this.onResourceTap,
    super.key,
  });
  final List<MemoResource> resources;
  final Function(MemoResource) onResourceTap;
  @override
  Widget build(BuildContext context) {
    int crossAxisCount;
    if (resources.length < 4) {
      crossAxisCount = resources.length;
    } else if (resources.length == 4) {
      crossAxisCount = 2;
    } else {
      crossAxisCount = 3;
    }

    return GridView.builder(
      shrinkWrap: true,
      physics: NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: crossAxisCount,
        crossAxisSpacing: 8.0,
        mainAxisSpacing: 8.0,
      ),
      itemCount: resources.length,
      itemBuilder: (context, index) {
        return MemoImageItem(resource: resources[index], fit: BoxFit.cover);
      },
    );
  }
}

class MemoImageItem extends StatelessWidget {
  const MemoImageItem({required this.resource, this.fit, super.key});
  final MemoResource resource;
  final BoxFit? fit;
  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: GestureDetector(
        onTap: () => showImageDialog(context, resource),
        child: Hero(
          tag: resource.name,
          child: CachedNetworkImage(
            imageUrl: resource.thumbnailUrl,
            fit: fit,
            httpHeaders: ApiClient.instance.requestHeaders,
            placeholder:
                (context, url) => Container(
                  height: 120,
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  alignment: Alignment.center,
                  child: const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
            errorWidget:
                (context, url, error) => Container(
                  height: 120,
                  padding: const EdgeInsets.all(12),
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  alignment: Alignment.center,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.broken_image_outlined,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        resource.filename,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
          ),
        ),
      ),
    );
  }
}

class MemoItem extends StatelessWidget {
  const MemoItem({
    required this.memo,
    this.isDetail = false,
    this.isExplore = false,
    super.key,
  });
  final Memo memo;
  final bool isDetail;
  final bool isExplore;

  Widget _buildExploreTitle(BuildContext context, Memo memo, bool isDetail) {
    final avatarUrl = memo.creatorAvatar;
    final resolvedAvatarUrl =
        avatarUrl.isEmpty
            ? ''
            : (avatarUrl.startsWith('http://') ||
                    avatarUrl.startsWith('https://'))
                ? avatarUrl
                : "${ApiClient.instance.baseUrl}$avatarUrl";
    return Padding(
      padding: const EdgeInsets.only(top: 12.0),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child:
                resolvedAvatarUrl.isEmpty
                    ? Icon(Icons.account_circle_outlined)
                    : CachedNetworkImage(
                      imageUrl: resolvedAvatarUrl,
                      width: 24,
                      height: 24,
                      placeholder:
                          (context, url) => Icon(Icons.account_circle_outlined),
                      errorWidget:
                          (context, url, error) =>
                              Icon(Icons.account_circle_outlined),
                    ),
          ),
          SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(memo.creatorName),
              Text(
                memo.getFormattedDisplayTime(context),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: Theme.of(context).hintColor,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildOwnTitle(BuildContext context, Memo memo, bool isDetail) {
    return Row(
      children: [
        Text(
          memo.getFormattedDisplayTime(context),
          style: Theme.of(
            context,
          ).textTheme.labelMedium?.copyWith(color: Theme.of(context).hintColor),
        ),
        Spacer(),
        if (memo.visibility != MemoVisibility.Private)
          Icon(
            size: 18,
            memo.visibility.systemIcon,
            color: Theme.of(context).hintColor,
          ),
        if (!isDetail) _buildMenuButton(context, memo),
      ],
    );
  }

  Widget _buildMenuButton(BuildContext context, Memo memo) {
    return PopupMenuButton(
      itemBuilder: createMemoOptionMenu(
        context: context,
        memo: memo,
        onShareClick: () async {
          Share.share(memo.content);
        },
        onArchiveClick: () async {
          await context
              .redux(userMemoProvider)
              .dispatchAsync(ArchiveMemoAction(memo, context));
        },
        onRestoreClick: () async {
          await context
              .redux(userMemoProvider)
              .dispatchAsync(RestoreMemoAction(memo, context));
        },
        onPinClick: () async {
          await context
              .redux(userMemoProvider)
              .dispatchAsync(PinMemoAction(memo));
        },
        onUnpinClick: () async {
          await context
              .redux(userMemoProvider)
              .dispatchAsync(UnpinMemoAction(memo));
        },
        onEditClick: () async {
          context.notifier(memoEditVMProvider).initMemo(memo);
          final r = await context.push<Memo>("/create_memo");
          if (r != null && context.mounted) {
            context.redux(userMemoProvider).dispatch(UpdateLocalMemoAction(r));
            context.rebuild(authProvider);
          }
        },
        onDeleteClick: () async {
          final confirmed = await showDialog<bool>(
            context: context,
            builder:
                (context) => AlertDialog(
                  content: Text(context.intl.delete_memo_confirm),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: Text(context.intl.button_cancel),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.error,
                        foregroundColor: Theme.of(context).colorScheme.onError,
                      ),
                      onPressed: () => Navigator.pop(context, true),
                      child: Text(context.intl.edit_delete),
                    ),
                  ],
                ),
          );

          if (confirmed == true && context.mounted) {
            await context
                .redux(userMemoProvider)
                .dispatchAsync(DeleteMemoAction(memo, context));
            if (context.mounted) {
              context.rebuild(authProvider);
            }
          }
        },
      ),
      icon: Icon(Icons.more_horiz_rounded),
    );
  }

  Widget _buildMemoContent(BuildContext context, Memo memo, bool isDetail) {
    return Padding(
      padding: const EdgeInsets.only(left: 12.0, right: 12.0, bottom: 12.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          isExplore
              ? _buildExploreTitle(context, memo, isDetail)
              : _buildOwnTitle(context, memo, isDetail),
          SizedBox(height: 5),
          MemoContent(
            nodes: memo.nodes,
            onCheckClicked: (taskItem) => onCheckChecked(context, memo, taskItem),
          ),
          SizedBox(height: 5),
          if (memo.resources.isNotEmpty)
            MemoResourceCard(
              resources: memo.resources,
              onResourceTap: (resource) {
                showImageDialog(context, resource);
              },
            ),
          _buildRelatedMemoCards(context, memo, isDetail),
        ],
      ),
    );
  }

  Widget _buildRelatedMemoCards(
    BuildContext context,
    Memo memo,
    bool isDetail,
  ) {
    if (memo.relations.isNotEmpty && !isDetail) {
      return RelatedMemoSimpleWidget(memo: memo);
    } else if (memo.relations.isNotEmpty && isDetail) {
      return Column(
        children:
            memo.relations.map((relation) {
              return RelatedMemoItem(
                memo:
                    memo.name == relation.memo.name
                        ? relation.relatedMemo
                        : relation.memo,
                isReference: memo.name == relation.memo.name,
              );
            }).toList(),
      );
    } else {
      return SizedBox.shrink();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Card.filled(
      borderOnForeground: true,
      margin: EdgeInsets.symmetric(vertical: 5, horizontal: 16),
      shape: RoundedRectangleBorder(
        // 新增边框形状
        side: BorderSide(
          color:
              memo.pinned
                  ? colorScheme.outline
                  : colorScheme.surfaceContainerHighest, // 使用主题颜色
          width: 1,
        ),
        borderRadius: BorderRadius.circular(12), // 保持与卡片原有圆角一致
      ),
      child: _buildMemoContent(context, memo, isDetail),
    );
  }
}

void _collectTaskItems(List<BaseNode> nodes, List<TaskListItem> out) {
  for (final node in nodes) {
    if (node is TaskListItem) {
      out.add(node);
    } else if (node is ListBlock) {
      _collectTaskItems(node.children, out);
    } else if (node is Blockquote) {
      _collectTaskItems(node.children, out);
    }
  }
}

String buildUpdatedTaskContent(Memo memo, TaskListItem toggledItem) {
  final allTasks = <TaskListItem>[];
  _collectTaskItems(memo.nodes, allTasks);
  final targetIdx = allTasks.indexWhere((t) => identical(t, toggledItem));
  if (targetIdx != -1) {
    final regex = RegExp(r'^([ \t]*[-*+][ \t]+)\[([ xX])\]([ \t])', multiLine: true);
    int currentIdx = 0;
    bool replaced = false;
    final updated = memo.content.replaceAllMapped(regex, (m) {
      if (currentIdx++ == targetIdx) {
        replaced = true;
        final mark = toggledItem.complete ? 'x' : ' ';
        return '${m.group(1)}[$mark]${m.group(3)}';
      }
      return m.group(0)!;
    });
    if (replaced) {
      return updated;
    }
  }
  return memo.nodes.join('');
}

void onCheckChecked(
  BuildContext context,
  Memo memo,
  TaskListItem toggledItem,
) async {
  final updatedContent = buildUpdatedTaskContent(memo, toggledItem);
  await context
      .redux(userMemoProvider)
      .dispatchAsync(UpdateMemoAction(memo, content: updatedContent));
}

void showImageDialog(BuildContext context, MemoResource resource) {
  showDialog(
    context: context,
    barrierColor: Colors.black.withOpacity(0.9), // 设置更深的背景颜色
    builder: (BuildContext context) {
      return Dialog(
        backgroundColor: Colors.transparent,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => Navigator.of(context).pop(),
          child: Center(
            child: InteractiveViewer(
              child: Hero(
                tag: resource.name,
                child: CachedNetworkImage(
                  imageUrl: resource.imageUrl,
                  httpHeaders: ApiClient.instance.requestHeaders,
                  placeholder:
                      (context, url) => CachedNetworkImage(
                        imageUrl: resource.thumbnailUrl,
                        fit: BoxFit.fitHeight,
                        httpHeaders: ApiClient.instance.requestHeaders,
                        errorWidget:
                            (context, url, error) => const Icon(
                              Icons.broken_image_outlined,
                              color: Colors.white70,
                              size: 48,
                            ),
                      ),
                  errorWidget:
                      (context, url, error) => const Icon(
                        Icons.broken_image_outlined,
                        color: Colors.white70,
                        size: 48,
                      ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class RelatedMemoSimpleWidget extends StatelessWidget {
  const RelatedMemoSimpleWidget({required this.memo, super.key});
  final Memo memo;
  @override
  Widget build(BuildContext context) {
    if (memo.relations.isEmpty) {
      return SizedBox.shrink();
    } else if (memo.relations.length == 1) {
      var arrowIcon = Icons.north_west_rounded;
      var text = context.intl.memo_reference_one(
        memo.relations.first.relatedMemo.snippet,
      );
      if (memo.relations.first.memo.name != memo.name) {
        arrowIcon = Icons.south_east_rounded;
        text = context.intl.memo_reference_by_one(
          memo.relations.first.relatedMemo.snippet,
        );
      }
      return GestureDetector(
        onTap: () {
          context.go('/${memo.name}');
        },
        child: Row(
          children: [
            Icon(arrowIcon, size: 16),
            SizedBox(width: 5),
            Text(text, maxLines: 1),
          ],
        ),
      );
    } else {
      var arrowIcon = Icons.link_rounded;
      var text = context.intl.memo_references(memo.relations.length);
      return GestureDetector(
        onTap: () {
          context.go('/${memo.name}');
        },
        child: Row(
          children: [
            Icon(arrowIcon, size: 16),
            SizedBox(width: 5),
            Text(text, maxLines: 1),
          ],
        ),
      );
    }
  }
}

PopupMenuItemBuilder createMemoOptionMenu({
  required context,
  required memo,
  Function? onDeleteClick,
  Function? onPinClick,
  Function? onUnpinClick,
  Function? onArchiveClick,
  Function? onRestoreClick,
  Function? onShareClick,
  Function? onEditClick,
}) {
  return (context) {
    return <PopupMenuEntry>[
      if (memo.state == MemoState.normal)
        memo.pinned
            ? PopupMenuItem(
              onTap: () => onUnpinClick?.call(),
              child: ListTile(
                leading: Icon(Icons.pin_drop_outlined),
                title: Text(context.intl.edit_Unpin),
              ),
            )
            : PopupMenuItem(
              onTap: () => onPinClick?.call(),
              child: ListTile(
                leading: Icon(Icons.push_pin_outlined),
                title: Text(context.intl.edit_pin),
              ),
            ),
      if (memo.state == MemoState.normal)
        PopupMenuItem(
          onTap: () => onShareClick?.call(),
          child: ListTile(
            leading: Icon(Icons.share_outlined),
            title: Text(context.intl.share),
          ),
        ),
      memo.state == MemoState.archived
          ? PopupMenuItem(
            onTap: () => onRestoreClick?.call(),
            child: ListTile(
              leading: Icon(Icons.restore_from_trash_outlined),
              title: Text(context.intl.edit_restore),
            ),
          )
          : PopupMenuItem(
            onTap: () => onArchiveClick?.call(),
            child: ListTile(
              leading: Icon(Icons.archive_outlined),
              title: Text(context.intl.edit_archive),
            ),
          ),
      if (memo.state == MemoState.normal)
        PopupMenuItem(
          onTap: () => onEditClick?.call(),
          child: ListTile(
            leading: Icon(Icons.edit_outlined),
            title: Text(context.intl.edit_edit),
          ),
        ),
      PopupMenuItem(
        onTap: () => onDeleteClick?.call(),
        child: ListTile(
          leading: Icon(Icons.delete_outline, color: Colors.red),
          title: Text(
            context.intl.edit_delete,
            style: Theme.of(
              context,
            ).textTheme.bodyLarge!.copyWith(color: Colors.red),
          ),
        ),
      ),
    ];
  };
}
