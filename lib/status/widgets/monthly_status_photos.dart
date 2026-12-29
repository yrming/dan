import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dan/app/navigation/navigation.dart';
import 'package:dan/app/theme/theme.dart';
import 'package:dan/app/widgets/widgets.dart';
import 'package:dan/status/models/status_image_gallery.dart';
import 'package:dan/status/widgets/status_body_text.dart';
import 'package:dan/status/widgets/status_list_item_tap_target.dart';
import 'package:dan/status/widgets/status_photo.dart';
import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:status_repository/status_repository.dart' as status_repository;

/// Lazily builds a personal photo album grouped by calendar month.
class MonthlyStatusPhotos extends StatefulWidget {
  const new({required this.statuses, super.key});

  final List<status_repository.Status> statuses;

  @override
  State<MonthlyStatusPhotos> createState() => _MonthlyStatusPhotosState();
}

class _MonthlyStatusPhotosState extends State<MonthlyStatusPhotos> {
  late List<_MonthlyPhotoRowData> _rows;
  late StatusImageGallery _gallery;

  @override
  void initState() {
    super.initState();
    _rebuildGroups();
  }

  @override
  void didUpdateWidget(covariant MonthlyStatusPhotos oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.statuses, widget.statuses) &&
        !listEquals(oldWidget.statuses, widget.statuses)) {
      _rebuildGroups();
    }
  }

  void _rebuildGroups() {
    // Group all loaded photos so page boundaries never split a month.
    final groups = <(int?, int?), List<status_repository.Status>>{};
    for (final status in widget.statuses) {
      if (status.photo == null) continue;
      final date = tryParseFanfouCreatedAt(status.createdAt);
      groups.putIfAbsent((date?.year, date?.month), () => []).add(status);
    }
    final rows = <_MonthlyPhotoRowData>[];
    final gallery = StatusImageGallery(
      statuses: groups.values.expand((photos) => photos),
    );
    final currentYear = DateTime.now().year;
    int? previousYear;
    for (final entry in groups.entries) {
      final (year, month) = entry.key;
      final photos = entry.value;
      for (var offset = 0; offset < photos.length; offset += 3) {
        final end = offset + 3 > photos.length ? photos.length : offset + 3;
        rows.add(
          _MonthlyPhotoRowData(
            firstStatusId: photos[offset].id,
            monthLabel: offset == 0
                ? month == null
                      ? '—'
                      : '${month.toString().padLeft(2, '0')}月'
                : null,
            yearLabel:
                offset == 0 &&
                    year != null &&
                    year != (previousYear ?? currentYear)
                ? '$year年'
                : null,
            startsMonth: offset == 0,
            endsMonth: end >= photos.length,
            statuses: photos.sublist(offset, end),
          ),
        );
      }
      previousYear = year;
    }
    _rows = rows;
    _gallery = gallery;
  }

  @override
  Widget build(BuildContext context) {
    return SliverList.builder(
      itemCount: _rows.length,
      itemBuilder: (context, index) {
        final row = _rows[index];
        return MonthlyPhotoRow(
          key: ValueKey(row.firstStatusId),
          monthLabel: row.monthLabel,
          yearLabel: row.yearLabel,
          startsMonth: row.startsMonth,
          endsMonth: row.endsMonth,
          children: [
            for (final status in row.statuses)
              _Photo(status: status, gallery: _gallery),
          ],
        );
      },
    );
  }
}

final class _MonthlyPhotoRowData {
  const new({
    required this.firstStatusId,
    required this.monthLabel,
    required this.yearLabel,
    required this.startsMonth,
    required this.endsMonth,
    required this.statuses,
  });

  final String firstStatusId;
  final String? monthLabel;
  final String? yearLabel;
  final bool startsMonth;
  final bool endsMonth;
  final List<status_repository.Status> statuses;
}

/// Shared geometry for album rows and their loading placeholders.
class MonthlyPhotoRow extends StatelessWidget {
  const new({
    required this.children,
    this.monthLabel,
    this.yearLabel,
    this.startsMonth = false,
    this.endsMonth = false,
    this.loading = false,
    super.key,
  });

  final List<Widget> children;
  final String? monthLabel;
  final String? yearLabel;
  final bool startsMonth;
  final bool endsMonth;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final sizing = context.appSizing;
    final gap = sizing.scaled(AppSpacing.xxs);
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: sizing.scaled(AppSpacing.md),
        end: sizing.scaled(AppSpacing.md),
        top: startsMonth ? sizing.scaled(AppSpacing.md) : gap,
        bottom: endsMonth ? sizing.scaled(AppSpacing.md) : 0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (yearLabel != null) ...[
            Text(
              yearLabel!,
              style: context.appTypography.statusBody.copyWith(
                fontSize: context.appSizing.scaled(18),
                fontWeight: FontWeight.w500,
              ),
            ),
            SizedBox(height: sizing.scaled(AppSpacing.lg)),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: sizing.scaled(AppLayout.momentsDateColumnWidth),
                child: loading && startsMonth
                    ? Align(
                        alignment: AlignmentDirectional.topStart,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(sizing.scaled(8)),
                          child: ColoredBox(
                            color: context.appColors.skeletonBase,
                            child: SizedBox(
                              width: sizing.scaled(32),
                              height: sizing.scaled(16),
                            ),
                          ),
                        ),
                      )
                    : monthLabel == null
                    ? null
                    : Text(
                        monthLabel!,
                        style: context.appTypography.statusBody,
                      ),
              ),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var index = 0; index < 3; index++) ...[
                      if (index > 0) SizedBox(width: gap),
                      Expanded(
                        child: AspectRatio(
                          aspectRatio: 1,
                          child: index < children.length
                              ? children[index]
                              : null,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Photo extends StatelessWidget {
  const new({required this.status, required this.gallery});

  final status_repository.Status status;
  final StatusImageGallery gallery;

  @override
  Widget build(BuildContext context) {
    final label = statusHtmlToPlainText(status.text);
    final heroTag = statusPhotoHeroTag(
      scope: 'monthly-photos',
      statusId: status.id,
      imageUrl: status.photo!.origin,
    );
    return Material(
      color: context.appColors.groupedBackground,
      borderRadius: BorderRadius.circular(AppLayout.albumPhotoRadius),
      clipBehavior: Clip.antiAlias,
      child: StatusListItemTapTarget(
        onTap: () => unawaited(
          context.pushNamed<void>(
            AppRouteName.statusImageViewer,
            queryParameters: {
              'url': status.photo!.origin,
              if (status.photo!.image != status.photo!.origin)
                'previewUrl': status.photo!.image,
              'semanticLabel': label,
              'heroTag': heroTag,
              'userId': status.author.id.isEmpty ? 'unknown' : status.author.id,
              'statusId': status.id,
            },
            extra: gallery,
          ),
        ),
        child: Semantics(
          image: true,
          label: label.isEmpty
              ? formatFanfouCalendarDate(status.createdAt)
              : label,
          child: Hero(
            tag: heroTag,
            transitionOnUserGestures: true,
            placeholderBuilder: (_, _, child) => child,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppLayout.albumPhotoRadius),
              child: CachedNetworkImage(
                imageUrl: status.photo!.image,
                fit: BoxFit.cover,
                memCacheHeight: (200 * MediaQuery.devicePixelRatioOf(context))
                    .ceil(),
                placeholder: (context, url) => AppShimmer(
                  semanticLabel: '',
                  child: ColoredBox(color: context.appColors.skeletonBase),
                ),
                errorWidget: (context, url, error) => Icon(
                  Icons.broken_image_outlined,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
