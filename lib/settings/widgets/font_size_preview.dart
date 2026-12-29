import 'package:dan/app/theme/theme.dart';
import 'package:dan/app/widgets/widgets.dart';
import 'package:dan/l10n/l10n.dart';
import 'package:dan/status/status.dart';
import 'package:material_ui/material_ui.dart';
import 'package:status_repository/status_repository.dart' as status_repository;

/// Previews font changes using the same message renderer as the timeline.
class FontSizePreview extends StatelessWidget {
  /// Creates a sample message with no navigation or status actions.
  const new({super.key});

  /// Bundled local avatar asset used by the offline preview card.
  static const previewAvatarAsset = 'assets/images/preview_avatar.jpg';

  @override
  Widget build(BuildContext context) {
    final authorName = context.l10n.appearanceFontPreviewName;
    final status = status_repository.Status(
      id: 'font-size-preview',
      text: context.l10n.appearanceFontPreviewText,
      createdAt: '2019-09-25',
      author: status_repository.StatusAuthor(
        id: '',
        name: authorName,
        screenName: '',
      ),
    );
    return Card(
      elevation: 0,
      color: Theme.of(context).colorScheme.surface,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: WeChatStatusListItem(
        status: status,
        authorName: authorName,
        avatar: UserAvatar(
          imageUrl: null,
          assetPath: previewAvatarAsset,
          semanticLabel: authorName,
          size: context.appSizing.statusAvatarSize,
          borderColor: context.appColors.divider,
          borderWidth: 0.5,
        ),
        onAuthorTap: null,
        onStatusTap: null,
      ),
    );
  }
}
