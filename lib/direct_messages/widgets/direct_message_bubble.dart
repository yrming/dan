import 'dart:async';

import 'package:dan/app/theme/theme.dart';
import 'package:direct_message_repository/direct_message_repository.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens an external direct-message link.
typedef DirectMessageExternalLinkLauncher = Future<bool> Function(Uri uri);

/// One direct-message bubble aligned by its sender.
class DirectMessageBubble extends StatelessWidget {
  /// Creates a direct message bubble row.
  const new({
    required this.message,
    required this.isSentByActiveAccount,
    this.avatarUrl,
    this.avatarSemanticLabel,
    this.onAvatarTap,
    this.onLongPress,
    this.externalLinkLauncher = _launchExternalLink,
    super.key,
  });

  /// Message to display.
  final DirectMessage message;

  /// Whether the active account sent [message].
  final bool isSentByActiveAccount;

  /// Avatar URL retained for API compatibility; avatars are not shown in chat.
  final String? avatarUrl;

  /// Semantic label retained for API compatibility; avatars are not shown.
  final String? avatarSemanticLabel;

  /// Tap callback retained for API compatibility; avatars are not shown.
  final VoidCallback? onAvatarTap;

  /// Called when the bubble is long-pressed, such as to open message actions.
  final VoidCallback? onLongPress;

  /// Opens a URL when the message consists of an HTTP or HTTPS link.
  final DirectMessageExternalLinkLauncher externalLinkLauncher;

  static const double _borderRadius = 10;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final bubbleColor = isSentByActiveAccount
        ? colors.directMessageOutgoingBubble
        : colors.directMessageIncomingBubble;
    final textColor = colors.textBase;
    final isDarkOutgoing =
        isSentByActiveAccount &&
        Theme.of(context).brightness == Brightness.dark;
    final linkColor = isDarkOutgoing ? textColor : colors.directMessageLinkText;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final bubble = Flexible(
      child: _MessageBubble(
        color: bubbleColor,
        textColor: textColor,
        linkColor: linkColor,
        underlineLinks: isDarkOutgoing,
        externalLinkLauncher: externalLinkLauncher,
        maxWidth: screenWidth * 0.72,
        text: message.text,
        onLongPress: onLongPress,
      ),
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: isSentByActiveAccount
          ? MainAxisAlignment.end
          : MainAxisAlignment.start,
      children: [bubble],
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const new({
    required this.color,
    required this.textColor,
    required this.linkColor,
    required this.underlineLinks,
    required this.externalLinkLauncher,
    required this.maxWidth,
    required this.text,
    this.onLongPress,
  });

  final Color color;
  final Color textColor;
  final Color linkColor;
  final bool underlineLinks;
  final DirectMessageExternalLinkLauncher externalLinkLauncher;
  final double maxWidth;
  final String text;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final sizing = context.appSizing;
    return GestureDetector(
      onLongPress: onLongPress,
      child: Container(
        constraints: BoxConstraints(maxWidth: maxWidth),
        padding: EdgeInsets.symmetric(
          horizontal: sizing.scaled(AppSpacing.sm),
          vertical: sizing.scaled(AppSpacing.xs),
        ),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(
            sizing.scaled(DirectMessageBubble._borderRadius),
          ),
        ),
        child: _DirectMessageText(
          text: text,
          textColor: textColor,
          linkColor: linkColor,
          underlineLinks: underlineLinks,
          externalLinkLauncher: externalLinkLauncher,
        ),
      ),
    );
  }
}

class _DirectMessageText extends StatefulWidget {
  const new({
    required this.text,
    required this.textColor,
    required this.linkColor,
    required this.underlineLinks,
    required this.externalLinkLauncher,
  });

  final String text;
  final Color textColor;
  final Color linkColor;
  final bool underlineLinks;
  final DirectMessageExternalLinkLauncher externalLinkLauncher;

  @override
  State<_DirectMessageText> createState() => _DirectMessageTextState();
}

class _DirectMessageTextSegment {
  const new({required this.text, this.recognizer});

  final String text;
  final TapGestureRecognizer? recognizer;
}

class _DirectMessageTextState extends State<_DirectMessageText> {
  final _recognizers = <TapGestureRecognizer>[];
  List<_DirectMessageTextSegment> _segments = const [];

  @override
  void initState() {
    super.initState();
    _rebuildSegments();
  }

  @override
  void didUpdateWidget(covariant _DirectMessageText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        oldWidget.externalLinkLauncher != widget.externalLinkLauncher) {
      _rebuildSegments();
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  void _rebuildSegments() {
    _disposeRecognizers();
    final segments = <_DirectMessageTextSegment>[];
    var offset = 0;
    for (final match in _urlPattern.allMatches(widget.text)) {
      final uri = _parseHttpUrl(match.group(0)!);
      if (uri == null) continue;
      if (match.start > offset) {
        segments.add(
          _DirectMessageTextSegment(
            text: widget.text.substring(offset, match.start),
          ),
        );
      }
      final recognizer = TapGestureRecognizer()
        ..onTap = () => unawaited(widget.externalLinkLauncher(uri));
      _recognizers.add(recognizer);
      segments.add(
        _DirectMessageTextSegment(
          text: match.group(0)!,
          recognizer: recognizer,
        ),
      );
      offset = match.end;
    }
    if (offset < widget.text.length) {
      segments.add(
        _DirectMessageTextSegment(text: widget.text.substring(offset)),
      );
    }
    if (segments.isEmpty) {
      segments.add(_DirectMessageTextSegment(text: widget.text));
    }
    _segments = segments;
  }

  @override
  Widget build(BuildContext context) {
    final style = context.appTypography.statusBody.copyWith(
      color: widget.textColor,
    );
    final linkStyle = style.copyWith(
      color: widget.linkColor,
      decoration: widget.underlineLinks ? TextDecoration.underline : null,
      decorationColor: widget.underlineLinks ? widget.linkColor : null,
    );
    final spans = <TextSpan>[
      for (final segment in _segments)
        if (segment.recognizer == null)
          TextSpan(text: segment.text)
        else
          TextSpan(
            text: segment.text,
            style: linkStyle,
            recognizer: segment.recognizer,
          ),
    ];

    return Text.rich(TextSpan(style: style, children: spans));
  }
}

final _urlPattern = RegExp(r'https?://[^\s]+', caseSensitive: false);

Uri? _parseHttpUrl(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      (uri.scheme != 'http' && uri.scheme != 'https')) {
    return null;
  }
  return uri;
}

Future<bool> _launchExternalLink(Uri uri) {
  return launchUrl(uri, mode: LaunchMode.externalApplication);
}
