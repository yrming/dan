import 'package:dan/app/theme/theme.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

/// Displays the shared illustration, or a message, for empty content.
class AppEmptyView extends StatelessWidget {
  /// Creates an empty view with an optional accessible description.
  ///
  /// When [message] is provided it is shown in place of the illustration.
  const new({this.message, this.semanticLabel, super.key});

  /// Message shown in place of the illustration.
  final String? message;

  /// Description announced by screen readers for the illustration.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final sizing = context.appSizing;
    final message = this.message;
    return Center(
      child: Padding(
        padding: EdgeInsets.all(sizing.scaled(AppSpacing.lg)),
        child: message != null
            ? Text(
                message,
                textAlign: TextAlign.center,
                style: context.appTypography.statusBody.copyWith(
                  color: context.appColors.textSecondary,
                ),
              )
            : Semantics(
                image: true,
                label: semanticLabel,
                child: ExcludeSemantics(
                  child: SvgPicture.asset(
                    'assets/icons/empty.svg',
                    width: sizing.scaled(48),
                    height: sizing.scaled(48),
                    colorFilter: ColorFilter.mode(
                      context.appColors.textSecondary,
                      BlendMode.srcIn,
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
