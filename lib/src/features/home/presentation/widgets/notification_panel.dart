import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../../../../shared/layout.dart';
import '../../../notifications/domain/app_notification.dart';
import '../../../notifications/domain/notification_time.dart';
import 'home_glass.dart';

/// The notifications tray: one large pane of glass with a scrolling column of
/// smaller ones inside it, one per notification, newest on top.
///
/// A tap opens a row whose title or message is cut, the way a task or a
/// `Baza` card opens, and shows the whole of it; another tap shuts it. Any
/// number may be open at once, and an open row stays open while the list
/// scrolls or a newer notification arrives above it.
class NotificationPanel extends StatefulWidget {
  const NotificationPanel({
    super.key,
    required this.notifications,
    required this.loading,
    required this.error,
    required this.onRetry,
    this.now,
  });

  final List<AppNotification> notifications;

  /// True before the first load has landed. A refresh over existing rows does
  /// not set this — the rows stay put and the pull indicator carries the news.
  final bool loading;

  final String? error;
  final VoidCallback onRetry;

  /// What "today" is for the dates on the rows. Tests pin it; the app leaves
  /// it to the clock.
  final DateTime? now;

  /// How many rows fit before the user has to scroll. Fixed by the design;
  /// the row height is derived from it rather than the other way round, so
  /// the count holds on every screen size.
  static const int visibleRows = 6;

  @override
  State<NotificationPanel> createState() => _NotificationPanelState();
}

class _NotificationPanelState extends State<NotificationPanel> {
  /// The keys of the open rows. By key rather than by place, so a row keeps
  /// its state when a new notification pushes it down the list.
  final Set<String> _open = <String>{};

  @override
  void didUpdateWidget(covariant NotificationPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_open.isEmpty ||
        identical(widget.notifications, oldWidget.notifications)) {
      return;
    }
    // A row trimmed off the inbox, or another account's, is forgotten.
    final Set<String> listed = <String>{
      for (final AppNotification n in widget.notifications) n.key,
    };
    _open.retainAll(listed);
  }

  void _toggle(String key) {
    setState(() {
      if (!_open.remove(key)) _open.add(key);
    });
  }

  @override
  Widget build(BuildContext context) {
    const int visibleRows = NotificationPanel.visibleRows;
    final List<AppNotification> notifications = widget.notifications;
    final String? error = widget.error;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(scaled(context, 38)),
        boxShadow: kTrayLift,
      ),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          AppGlassSurface(
            style: glassAtRadius(kNotificationTrayGlass, scaled(context, 38)),
            cornerRadius: scaled(context, 38),
            child: const SizedBox.expand(),
          ),
          Padding(
            padding: EdgeInsets.all(scaled(context, 12)),
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final double gap = scaled(context, 9);
                // Six rows and five gaps fill the tray exactly, so the sixth row
                // ends flush with the bottom rather than half-cut — a clipped
                // row reads as a rendering fault, not as an invitation to
                // scroll.
                //
                // Floored, because the tray is whatever the greeting and the
                // stat pills leave behind: squeeze it hard enough — a short
                // screen, a large system font — and the arithmetic goes
                // negative, which is a layout assertion rather than a small
                // row. Below the floor, fewer than six fit and the list
                // scrolls sooner.
                final double rowHeight = math.max(
                  scaled(context, 44),
                  (constraints.maxHeight - gap * (visibleRows - 1)) /
                      visibleRows,
                );
                final double rowRadius = (rowHeight / 2).clamp(
                  0.0,
                  scaled(context, 26),
                );

                if (widget.loading) {
                  return const Center(
                    child: SizedBox(
                      width: 26,
                      height: 26,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          kGlassInkMuted,
                        ),
                      ),
                    ),
                  );
                }
                if (error != null || notifications.isEmpty) {
                  // Scrollable even with nothing in it, so the pull-to-refresh
                  // above still has something to listen to — an empty tray is
                  // exactly when someone reaches for it.
                  return _Pullable(
                    height: constraints.maxHeight,
                    child: error != null
                        ? _TrayMessage(
                            text: error,
                            action: ('Yenidən cəhd edin', widget.onRetry),
                          )
                        : const _TrayMessage(
                            text: 'Hələ heç bir bildiriş yoxdur',
                          ),
                  );
                }

                // The outer tray and the moving row lenses are siblings. That
                // keeps glass scopes from nesting (which produced the old
                // rectangular texture artefact), while each row lens now
                // lives in the same list item as its text and travels with it.
                return ClipRect(
                  clipBehavior: Clip.hardEdge,
                  child: ScrollConfiguration(
                    // Android's stretch overscroll isolates the list's
                    // content into its own layer, and a lens that can no
                    // longer see the real backdrop paints black at both
                    // scroll edges. Rows are lenses, so the stretch goes.
                    behavior: const MaterialScrollBehavior().copyWith(
                      overscroll: false,
                    ),
                    child: ListView.builder(
                      padding: EdgeInsets.zero,
                      clipBehavior: Clip.hardEdge,
                      physics: const AlwaysScrollableScrollPhysics(),
                      itemCount: notifications.length,
                      // No fixed extent: an open row is as tall as its text.
                      findChildIndexCallback: (Key key) {
                        if (key is! ValueKey<String>) return null;
                        final int index = notifications.indexWhere(
                          (AppNotification n) => n.key == key.value,
                        );
                        return index < 0 ? null : index;
                      },
                      itemBuilder: (BuildContext context, int index) {
                        final AppNotification notification =
                            notifications[index];
                        return RepaintBoundary(
                          key: ValueKey<String>(notification.key),
                          child: Padding(
                            padding: EdgeInsets.only(bottom: gap),
                            child: _NotificationRow(
                              notification: notification,
                              stamp: notificationStamp(
                                notification.createdAt,
                                now: widget.now,
                              ),
                              height: rowHeight,
                              radius: rowRadius,
                              expanded: _open.contains(notification.key),
                              onToggle: () => _toggle(notification.key),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// One notification. Shut, it is the design's row: the title and the date on
/// one line, the message on the next, each cut to its line. Open, it is as
/// tall as its whole title and message.
///
/// It opens the way the task and `Baza` cards do — their timing and curves,
/// and the same blend: the pane grows between its two heights while each cut
/// line gives way to its whole text. The glass is never faded or cross-faded:
/// one pane changes size, and the shader draws it from the same baked
/// picture at whatever size it has on that frame.
class _NotificationRow extends StatefulWidget {
  const _NotificationRow({
    required this.notification,
    required this.stamp,
    required this.height,
    required this.radius,
    required this.expanded,
    required this.onToggle,
  });

  final AppNotification notification;

  /// When it arrived — `Bu gün, 14:32` — already phrased.
  final String stamp;

  /// The shut row's height, which the tray's six-row arithmetic decides.
  final double height;
  final double radius;

  final bool expanded;
  final VoidCallback onToggle;

  @override
  State<_NotificationRow> createState() => _NotificationRowState();
}

class _NotificationRowState extends State<_NotificationRow>
    with SingleTickerProviderStateMixin {
  // The task card's timing, which every Baza card shares.
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    reverseDuration: const Duration(milliseconds: 360),
    value: widget.expanded ? 1 : 0,
  );

  late final Animation<double> _open = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInOutCubic,
  );

  @override
  void didUpdateWidget(covariant _NotificationRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.expanded == oldWidget.expanded) return;
    if (widget.expanded) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final TextStyle titleStyle = TextStyle(
      color: kGlassInk,
      fontFamily: 'Poppins',
      // Medium, not regular: it is the only thing separating this line from
      // the message under it, now that both are Poppins.
      fontWeight: FontWeight.w500,
      // A notch below what CalSans took here. Poppins sets wider at the
      // same size.
      fontSize: responsive(context, factor: 0.037, min: 13, max: 16),
      height: 1.15,
      letterSpacing: -0.2,
    );
    final TextStyle stampStyle = TextStyle(
      color: kGlassInkMuted,
      fontFamily: 'Poppins',
      fontWeight: FontWeight.w400,
      fontSize: responsive(context, factor: 0.03, min: 11, max: 13),
      height: 1.15,
    );
    final TextStyle messageStyle = TextStyle(
      color: kGlassInkMuted,
      fontFamily: 'Poppins',
      fontWeight: FontWeight.w400,
      fontSize: responsive(context, factor: 0.034, min: 12, max: 14.5),
      height: 1.2,
    );

    final String body = widget.notification.body.trim();
    // Shut, one line: a message's own lines are joined with a dot rather
    // than cut at the first break — a check-in's second line is its reason:
    // `Saat 09:14 · 14 dəq gecikmə · Səbəb: …`. Open, they are lines again.
    final String messageShut = body
        .replaceAll(RegExp(r'\s*\n\s*'), ' · ')
        .replaceAll(RegExp(r'[ \t]+'), ' ');
    final String messageOpen = body
        .split('\n')
        .map((String line) => line.trim().replaceAll(RegExp(r'[ \t]+'), ' '))
        .where((String line) => line.isNotEmpty)
        .join('\n');
    final double side = scaled(context, 16);
    final double stampGap = scaled(context, 10);
    final double lineGap = scaled(context, 3);

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final TextScaler scaler = MediaQuery.textScalerOf(context);
        final TextDirection direction = Directionality.of(context);
        final _Fold fold = _Fold.measure(
          width: constraints.maxWidth - side * 2,
          stampGap: stampGap,
          lineGap: lineGap,
          title: widget.notification.title,
          stamp: widget.stamp,
          messageShut: messageShut,
          messageOpen: messageOpen,
          titleStyle: titleStyle,
          stampStyle: stampStyle,
          messageStyle: messageStyle,
          scaler: scaler,
          direction: direction,
        );
        // The shut row centres its two lines; open, the same inset sits
        // above and below the whole text.
        final double inset = math.max(
          0.0,
          (widget.height - fold.shutHeight) / 2,
        );
        final double openHeight = math.max(
          widget.height,
          fold.openHeight + inset * 2,
        );

        final Widget pane = AnimatedBuilder(
          animation: _open,
          builder: (BuildContext context, _) {
            final double t = _open.value;
            return SizedBox(
              height: lerpDouble(widget.height, openHeight, t)!,
              child: AppGlassSurface(
                style: glassAtRadius(kNotificationRowGlass, widget.radius),
                cornerRadius: widget.radius,
                // Positioned with no bottom: the text takes the height
                // it needs at this moment and the pane, clipped,
                // decides how much shows — never an overflow.
                child: Stack(
                  children: <Widget>[
                    Positioned(
                      top: inset,
                      left: side,
                      right: side,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          // The date sits at the end of the title's
                          // first line, on its baseline, the way a
                          // phone's own notification list sets it. It
                          // never gives way: it is short and fixed, and
                          // the title is what is cut or wraps.
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: <Widget>[
                              Expanded(
                                child: _Unfold(
                                  shut: widget.notification.title,
                                  open: widget.notification.title,
                                  style: titleStyle,
                                  shutHeight: fold.titleShut,
                                  openHeight: fold.titleOpen,
                                  folds: fold.titleFolds,
                                  t: t,
                                ),
                              ),
                              SizedBox(width: stampGap),
                              Text(
                                widget.stamp,
                                maxLines: 1,
                                softWrap: false,
                                style: stampStyle,
                              ),
                            ],
                          ),
                          if (messageShut.isNotEmpty) ...<Widget>[
                            SizedBox(height: lineGap),
                            _Unfold(
                              shut: messageShut,
                              open: messageOpen,
                              style: messageStyle,
                              shutHeight: fold.messageShut,
                              openHeight: fold.messageOpen,
                              folds: fold.messageFolds,
                              t: t,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
        // A row with nothing cut has nothing to open: it stays the
        // design's row and does not answer a tap.
        if (!fold.folds) return pane;
        return Semantics(
          button: true,
          expanded: widget.expanded,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onToggle,
            child: pane,
          ),
        );
      },
    );
  }
}

/// A row's text, measured shut and open at the width it has.
class _Fold {
  const _Fold({
    required this.titleShut,
    required this.titleOpen,
    required this.titleFolds,
    required this.messageShut,
    required this.messageOpen,
    required this.messageFolds,
    required this.lineGap,
  });

  factory _Fold.measure({
    required double width,
    required double stampGap,
    required double lineGap,
    required String title,
    required String stamp,
    required String messageShut,
    required String messageOpen,
    required TextStyle titleStyle,
    required TextStyle stampStyle,
    required TextStyle messageStyle,
    required TextScaler scaler,
    required TextDirection direction,
  }) {
    TextPainter paint(
      String text,
      TextStyle style, {
      int? maxLines,
      double maxWidth = double.infinity,
    }) => TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: direction,
      textScaler: scaler,
      maxLines: maxLines,
      ellipsis: maxLines == null ? null : '…',
    )..layout(maxWidth: maxWidth);

    final TextPainter stampLine = paint(stamp, stampStyle, maxLines: 1);
    final double titleWidth = math.max(0.0, width - stampGap - stampLine.width);
    stampLine.dispose();

    final TextPainter titleLine = paint(title, titleStyle, maxLines: 1);
    // Open, nothing is cut: the whole point of opening is the whole text.
    final TextPainter titleAll = paint(title, titleStyle, maxWidth: titleWidth);
    // A hair of slack, so rounding does not decide whether a line is cut.
    final bool titleFolds = titleLine.width > titleWidth + 0.5;
    final double titleShut = titleLine.height;
    final double titleOpen = titleFolds ? titleAll.height : titleShut;
    titleLine.dispose();
    titleAll.dispose();

    double messageShutHeight = 0;
    double messageOpenHeight = 0;
    bool messageFolds = false;
    if (messageShut.isNotEmpty) {
      final TextPainter line = paint(messageShut, messageStyle, maxLines: 1);
      final TextPainter all = paint(messageOpen, messageStyle, maxWidth: width);
      // Only a cut line opens. One that fits stays as it is, even when its
      // dots stand for line breaks: there is nothing more to read.
      messageFolds = line.width > width + 0.5;
      messageShutHeight = line.height;
      messageOpenHeight = messageFolds ? all.height : line.height;
      line.dispose();
      all.dispose();
    }

    return _Fold(
      titleShut: titleShut,
      titleOpen: titleOpen,
      titleFolds: titleFolds,
      messageShut: messageShutHeight,
      messageOpen: messageOpenHeight,
      messageFolds: messageFolds,
      lineGap: messageShut.isEmpty ? 0 : lineGap,
    );
  }

  final double titleShut;
  final double titleOpen;
  final bool titleFolds;
  final double messageShut;
  final double messageOpen;
  final bool messageFolds;
  final double lineGap;

  double get shutHeight => titleShut + lineGap + messageShut;
  double get openHeight => titleOpen + lineGap + messageOpen;

  /// Whether anything is cut, and so whether the row opens at all.
  bool get folds => titleFolds || messageFolds;
}

/// One line of a row's text, cut while shut and whole while open.
///
/// Between the two the line's box grows from one line's height to the whole
/// text's, and the cut line fades as the whole one comes in over it — the
/// `Baza` cards' blend. Only the words fade, never the glass under them.
/// Text that is whole on one line is drawn plainly and never moves.
class _Unfold extends StatelessWidget {
  const _Unfold({
    required this.shut,
    required this.open,
    required this.style,
    required this.shutHeight,
    required this.openHeight,
    required this.folds,
    required this.t,
  });

  final String shut;
  final String open;
  final TextStyle style;
  final double shutHeight;
  final double openHeight;
  final bool folds;
  final double t;

  @override
  Widget build(BuildContext context) {
    final Text shutLine = Text(
      shut,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    if (!folds || t <= 0) return shutLine;
    final Text whole = Text(open, style: style);
    if (t >= 1) return whole;

    return ClipRect(
      child: SizedBox(
        height: lerpDouble(shutHeight, openHeight, t),
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minHeight: 0,
          maxHeight: double.infinity,
          child: Stack(
            children: <Widget>[
              Opacity(opacity: t, child: whole),
              Opacity(opacity: 1 - t, child: shutLine),
            ],
          ),
        ),
      ),
    );
  }
}

/// Makes a non-scrolling tray state answer a pull anyway.
class _Pullable extends StatelessWidget {
  const _Pullable({required this.height, required this.child});

  final double height;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ScrollConfiguration(
      behavior: const MaterialScrollBehavior().copyWith(overscroll: false),
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: SizedBox(height: height, child: child),
      ),
    );
  }
}

/// Whatever the tray has to say when it has no rows to show.
class _TrayMessage extends StatelessWidget {
  const _TrayMessage({required this.text, this.action});

  final String text;

  /// Label and callback for an optional button under the message.
  final (String, VoidCallback)? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: scaled(context, 24)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: kGlassInkMuted,
                fontFamily: 'Poppins',
                fontSize: scaled(context, 14),
                height: 1.35,
              ),
            ),
            if (action != null) ...<Widget>[
              SizedBox(height: scaled(context, 14)),
              TextButton(
                onPressed: action!.$2,
                style: TextButton.styleFrom(
                  foregroundColor: kGlassInk,
                  textStyle: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: scaled(context, 14),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                child: Text(action!.$1),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
