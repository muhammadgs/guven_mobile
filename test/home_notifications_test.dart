import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:guven_mobile/src/features/home/presentation/widgets/notification_panel.dart';
import 'package:guven_mobile/src/features/notifications/domain/app_notification.dart';
import 'package:guven_mobile/src/features/notifications/domain/notification_time.dart';
import 'package:guven_mobile/src/shared/glass/app_glass.dart';
import 'package:guven_mobile/src/shared/layout.dart';

void main() {
  group('notificationStamp', () {
    final DateTime now = DateTime(2026, 11, 27, 15, 40);

    test('today and yesterday are named, with the time', () {
      expect(
        notificationStamp(DateTime(2026, 11, 27, 9, 5), now: now),
        'Bu gün, 09:05',
      );
      expect(
        notificationStamp(DateTime(2026, 11, 26, 23, 50), now: now),
        'Dünən, 23:50',
      );
    });

    test('calendar days, not 24-hour spans', () {
      // Twenty minutes ago, but across midnight: that is yesterday.
      expect(
        notificationStamp(
          DateTime(2026, 11, 26, 23, 50),
          now: DateTime(2026, 11, 27, 0, 10),
        ),
        'Dünən, 23:50',
      );
      // Across a month boundary.
      expect(
        notificationStamp(
          DateTime(2026, 11, 30, 8, 0),
          now: DateTime(2026, 12, 1, 8, 0),
        ),
        'Dünən, 08:00',
      );
    });

    test(
      'earlier this year is a day and month; another year drops the time',
      () {
        expect(
          notificationStamp(DateTime(2026, 3, 4, 7, 30), now: now),
          '04.03, 07:30',
        );
        expect(
          notificationStamp(DateTime(2025, 11, 25, 14, 32), now: now),
          '25.11.2025',
        );
      },
    );

    test('a stamp a little ahead of the phone clock is still today', () {
      expect(
        notificationStamp(DateTime(2026, 11, 27, 15, 42), now: now),
        'Bu gün, 15:42',
      );
    });
  });

  group('NotificationPanel', () {
    final DateTime now = DateTime(2026, 11, 27, 15, 40);

    testWidgets('a row shows the title, the date beside it and the message', (
      WidgetTester tester,
    ) async {
      await _pumpPanel(tester, const Size(390, 844), <AppNotification>[
        _note(
          1,
          'Yeni tapşırıq',
          'Saat 09:14 · 14 dəq gecikmə\nSəbəb: tıxac',
          DateTime(2026, 11, 27, 9, 5),
        ),
        _note(2, 'Xatırlatma', '', DateTime(2025, 1, 2, 10, 0)),
      ], now: now);

      expect(find.text('Yeni tapşırıq'), findsOneWidget);
      expect(find.text('Bu gün, 09:05'), findsOneWidget);
      // A message's own lines are joined on its one line.
      expect(
        find.text('Saat 09:14 · 14 dəq gecikmə · Səbəb: tıxac'),
        findsOneWidget,
      );
      expect(find.text('02.01.2025'), findsOneWidget);

      // Beside the title, on its line — not under it.
      final Rect title = tester.getRect(find.text('Yeni tapşırıq'));
      final Rect stamp = tester.getRect(find.text('Bu gün, 09:05'));
      expect(stamp.left, greaterThan(title.right));
      expect(stamp.top, lessThan(title.bottom));
      expect(stamp.bottom, greaterThan(title.top));
    });

    testWidgets('an empty list says so', (WidgetTester tester) async {
      await _pumpPanel(tester, const Size(390, 844), const <AppNotification>[]);
      expect(find.text('Hələ heç bir bildiriş yoxdur'), findsOneWidget);
    });

    // The same rows on every phone: the date stays whole and inside its row,
    // a long title is what gives way, and nothing overflows.
    for (final (String name, Size size) in <(String, Size)>[
      ('iPhone SE', const Size(320, 568)),
      ('16:9 phone', const Size(360, 640)),
      ('S23', const Size(360, 780)),
      ('S23 Ultra', const Size(384, 824)),
      ('iPhone 14 Pro', const Size(393, 852)),
      ('iPad 11"', const Size(834, 1194)),
    ]) {
      for (final double fontScale in <double>[1.0, 1.2]) {
        testWidgets('$name at font scale $fontScale', (
          WidgetTester tester,
        ) async {
          await _pumpPanel(
            tester,
            size,
            <AppNotification>[
              _note(
                1,
                'Sizə "Natural Meat MMC" şirkəti üçün yeni tapşırıq təyin edildi',
                'Uzun bir mesaj ki, bir sətrə heç vaxt sığmayacaq və kəsilməlidir',
                DateTime(2026, 11, 27, 9, 5),
              ),
              _note(2, 'Qısa', 'Mesaj', DateTime(2026, 3, 4, 7, 30)),
            ],
            now: now,
            fontScale: fontScale,
          );
          expect(tester.takeException(), isNull);

          // The date sits on the title's line without making it any taller,
          // so a row holds exactly what it held before the date was added.
          final Finder title = find.textContaining('Natural Meat');
          final Finder line = find
              .ancestor(of: title, matching: find.byType(Row))
              .first;
          expect(
            tester.getSize(line).height,
            closeTo(tester.getSize(title).height, 0.01),
          );

          for (final String text in <String>['Bu gün, 09:05', '04.03, 07:30']) {
            final Finder stamp = find.text(text);
            final RenderParagraph paragraph = tester.renderObject(stamp);
            expect(
              paragraph.size.width,
              greaterThanOrEqualTo(
                paragraph.getMaxIntrinsicWidth(double.infinity) - 0.5,
              ),
              reason: '$text is cut on $name',
            );
            final Finder row = find
                .ancestor(of: stamp, matching: find.byType(Padding))
                .first;
            expect(
              tester.getRect(stamp).right,
              lessThanOrEqualTo(tester.getRect(row).right - 1),
            );
          }

          // Opened, nothing is cut any more and every word is inside its own
          // pane of glass. (On a wide screen nothing was cut to begin with,
          // and the tap does nothing.)
          await tester.tap(title);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          for (final Finder text in <Finder>[
            find.textContaining('Natural Meat'),
            find.textContaining('Uzun bir mesaj'),
          ]) {
            expect(text, findsOneWidget);
            expect(
              _paragraph(tester, text).didExceedMaxLines,
              isFalse,
              reason: 'still cut open on $name',
            );
            final Rect glass = tester.getRect(_glassOf(text));
            final Rect words = tester.getRect(text);
            expect(words.bottom, lessThanOrEqualTo(glass.bottom + 0.01));
            expect(words.right, lessThanOrEqualTo(glass.right));
          }
        });
      }
    }
  });

  group('a tap on a row', () {
    final DateTime now = DateTime(2026, 11, 27, 15, 40);
    const String title =
        'Sizə "Natural Meat MMC" şirkəti üçün yeni tapşırıq təyin edildi';
    const String body =
        'Saat 09:14 · 14 dəq gecikmə\n'
        'Səbəb: yolda qəza olub, maşınlar bir saatdır yerindən tərpənmir';
    const String shutMessage =
        'Saat 09:14 · 14 dəq gecikmə · '
        'Səbəb: yolda qəza olub, maşınlar bir saatdır yerindən tərpənmir';
    const Size phone = Size(390, 844);

    List<AppNotification> rows() => <AppNotification>[
      _note(1, title, body, DateTime(2026, 11, 27, 9, 5)),
      _note(2, 'Qısa', 'Mesaj', DateTime(2026, 11, 26, 7, 30)),
    ];
    Finder item(int id) => find.byKey(ValueKey<String>('api:$id'));

    testWidgets('opens a cut row to its whole text, and another shuts it', (
      WidgetTester tester,
    ) async {
      await _pumpPanel(tester, phone, rows(), now: now);
      final Size shut = tester.getSize(item(1));
      final double below = tester.getTopLeft(item(2)).dy;
      expect(_paragraph(tester, find.text(title)).didExceedMaxLines, isTrue);
      expect(find.text(shutMessage), findsOneWidget);

      await tester.tap(find.text(title));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      // On the way: taller than shut, the cut title fading out over the
      // whole one fading in.
      final double halfway = tester.getSize(item(1)).height;
      expect(halfway, greaterThan(shut.height));
      expect(find.text(title), findsNWidgets(2));
      expect(tester.takeException(), isNull);

      await tester.pumpAndSettle();
      final Size open = tester.getSize(item(1));
      expect(open.height, greaterThan(halfway));
      expect(open.width, shut.width);
      expect(find.text(title), findsOneWidget);
      expect(_paragraph(tester, find.text(title)).didExceedMaxLines, isFalse);
      // Open, the message's own lines are lines again.
      expect(find.text(shutMessage), findsNothing);
      final Finder message = find.text(body);
      expect(message, findsOneWidget);
      expect(_paragraph(tester, message).didExceedMaxLines, isFalse);
      expect(
        tester.getRect(message).bottom,
        lessThanOrEqualTo(tester.getRect(_glassOf(message)).bottom),
      );
      // The row below makes room rather than being covered.
      expect(
        tester.getTopLeft(item(2)).dy - below,
        closeTo(open.height - shut.height, 0.01),
      );

      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(tester.getSize(item(1)), shut);
      expect(tester.getTopLeft(item(2)).dy, closeTo(below, 0.01));
      expect(find.text(shutMessage), findsOneWidget);
      expect(find.text(body), findsNothing);
    });

    testWidgets('a row with nothing cut does not open', (
      WidgetTester tester,
    ) async {
      await _pumpPanel(tester, phone, rows(), now: now);
      final Size before = tester.getSize(item(2));
      await tester.tap(find.text('Qısa'));
      await tester.pumpAndSettle();
      expect(tester.getSize(item(2)), before);
    });

    testWidgets('an open row stays open when a newer one arrives above it', (
      WidgetTester tester,
    ) async {
      await _pumpPanel(tester, phone, rows(), now: now);
      final Size shut = tester.getSize(item(1));
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      final Size open = tester.getSize(item(1));

      await _pumpPanel(tester, phone, <AppNotification>[
        _note(3, 'Ən yeni', 'Mesaj', DateTime(2026, 11, 27, 15, 0)),
        ...rows(),
      ], now: now);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(item(1)).dy,
        greaterThan(tester.getTopLeft(item(3)).dy),
      );
      expect(tester.getSize(item(1)), open);
      expect(tester.getSize(item(2)).height, lessThan(open.height));

      // Once it has left the list it is forgotten: back, it comes back shut.
      await _pumpPanel(tester, phone, <AppNotification>[rows()[1]], now: now);
      await _pumpPanel(tester, phone, rows(), now: now);
      await tester.pumpAndSettle();
      expect(tester.getSize(item(1)), shut);
    });
  });
}

RenderParagraph _paragraph(WidgetTester tester, Finder text) =>
    tester.renderObject<RenderParagraph>(text);

/// The pane of glass a row's text sits in.
Finder _glassOf(Finder text) =>
    find.ancestor(of: text, matching: find.byType(AppGlassSurface)).first;

AppNotification _note(int id, String title, String body, DateTime at) =>
    AppNotification(
      key: 'api:$id',
      kind: NotificationKind.general,
      title: title,
      body: body,
      createdAt: at,
    );

Future<void> _pumpPanel(
  WidgetTester tester,
  Size size,
  List<AppNotification> notifications, {
  DateTime? now,
  double fontScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (BuildContext context) {
          return MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(fontScale)),
            child: Builder(
              builder: (BuildContext context) {
                // The home screen's own sides: 24pt in from each edge.
                final double side = scaled(context, 24);
                return Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: side,
                    // About the share of the screen the tray gets under the
                    // greeting and the counts, so rows keep their real height.
                    vertical: size.height * 0.2,
                  ),
                  child: NotificationPanel(
                    notifications: notifications,
                    loading: false,
                    error: null,
                    onRetry: () {},
                    now: now,
                  ),
                );
              },
            ),
          );
        },
      ),
    ),
  );
  await tester.pump();
}
