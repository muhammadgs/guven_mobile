import 'package:flutter/foundation.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../data/notification_store.dart';
import '../domain/app_notification.dart';
import '../domain/notification_sources.dart';

/// What one check found.
class NotificationSyncResult {
  const NotificationSyncResult({required this.fresh, required this.unread});

  static const NotificationSyncResult none = NotificationSyncResult(
    fresh: <AppNotification>[],
    unread: 0,
  );

  /// New since the last check, oldest first — the order to post them in, so
  /// the newest ends up on top of the shade.
  final List<AppNotification> fresh;

  /// What the badge should say.
  final int unread;
}

/// Asks the backend what is new and files it.
///
/// There is no push channel to this app: the backend keeps no device tokens
/// and sends nothing (probed 2026-11-15 — no `/devices`, `/push/*` or
/// `fcm-token` route exists, and the website has no Firebase either). So the
/// app does what the website's bell does — asks — and the same class answers
/// for the open app's minute-by-minute check and for the background check the
/// operating system wakes every quarter of an hour.
///
/// The website's bell's sources, plus the owner's attendance:
/// * `GET /notifications/recent` — what the backend filed for this user;
/// * `GET /tasks/detailed` — a task assigned to me that I have not seen;
/// * `GET /attendance/company/{code}/history` — for the owner only, today's
///   check-ins and check-outs of everyone else;
/// * `GET /tasks/detailed?status=completed` — my task, finished by someone
///   else;
/// * `GET /notes/` — a note somebody shared with me;
/// * `GET /protocols/` — a protocol somebody made with me in it.
///
/// The last three are slow news and heavy answers, so the open app asks for
/// them every [slowEvery] rather than every minute; the background check and
/// a pull ask for everything.
class NotificationSync {
  NotificationSync({
    required this._client,
    required this._store,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final ApiClient _client;
  final NotificationStore _store;
  final DateTime Function() _clock;

  /// The statuses the website's bell asks for. A task in any other state is
  /// not one anybody needs to be told about.
  static const String activeTaskStatuses =
      'pending,in_progress,waiting,overdue,pending_approval,paused,'
      'approval_overdue';

  /// How many keys a list-shaped source remembers. Comfortably more than the
  /// 50 rows each one is read in, so a row that stays in the list for months
  /// is never forgotten and announced again.
  static const int _seenLimit = 400;

  /// How often the open app asks the slow sources.
  static const Duration slowEvery = Duration(minutes: 5);

  Future<NotificationSyncResult>? _running;

  /// When this instance last asked the slow sources. The background check
  /// builds a new instance every time, so it always asks.
  DateTime? _slowAt;

  /// Runs one check. Overlapping calls share the one in flight.
  ///
  /// [foreground] marks the open app's own checks: it stamps the beat that
  /// keeps the background check out of the way, and asks the slow sources
  /// only every [slowEvery] — unless [full], which a pull asks for.
  Future<NotificationSyncResult> run({
    bool foreground = false,
    bool full = false,
  }) {
    return _running ??= _run(foreground: foreground, full: full).whenComplete(
      () {
        _running = null;
      },
    );
  }

  Future<NotificationSyncResult> _run({
    required bool foreground,
    required bool full,
  }) async {
    final NotificationState? before = await _store.load();
    if (before == null) return NotificationSyncResult.none;
    final NotificationProfile profile = before.profile;
    final String? company = profile.companyCode;
    final DateTime started = _clock();
    final DateTime? slowAt = _slowAt;
    final bool slow =
        full ||
        !foreground ||
        slowAt == null ||
        started.difference(slowAt) >= slowEvery;
    if (slow) _slowAt = started;
    Future<Object?> slowly(String endpoint, Map<String, String> query) =>
        slow ? _ask(endpoint, query) : Future<Object?>.value(_skipped);

    final List<Object?> answers = await Future.wait(<Future<Object?>>[
      _ask('/notifications/recent', <String, String>{'limit': '50'}),
      _ask('/tasks/detailed', <String, String>{
        'page': '1',
        'limit': '50',
        'status': activeTaskStatuses,
      }),
      if (profile.isOwner && company != null)
        _ask(
          '/attendance/company/${Uri.encodeComponent(company)}/history',
          <String, String>{'days': '1', 'include_inactive': 'false'},
        )
      else
        Future<Object?>.value(_skipped),
      slowly('/tasks/detailed', <String, String>{
        'page': '1',
        'limit': '50',
        'status': 'completed',
      }),
      slowly('/notes/', <String, String>{
        'is_archived': 'false',
        'limit': '50',
      }),
      slowly('/protocols/', <String, String>{'limit': '50'}),
    ]);

    // Read again: the requests took a while, and the other side — the app or
    // the background check — may have filed something meanwhile, or the user
    // may have signed out.
    final NotificationState? state = await _store.load();
    if (state == null || !state.profile.sameAs(profile)) {
      return NotificationSyncResult.none;
    }

    final DateTime now = _clock();
    // Everything the sources answered with, news or not — the inbox lists it
    // all, the way the website's bell does.
    final List<AppNotification> found = <AppNotification>[];
    List<AppNotification> file(
      String source,
      List<AppNotification> candidates, {
      bool Function(String key)? keep,
    }) {
      found.addAll(candidates);
      return _file(state, source, candidates, keep: keep);
    }

    final List<AppNotification> fresh =
        <AppNotification>[
          if (answers[0] != _failed)
            ...file('backend', NotificationSources.backend(answers[0])),
          if (answers[1] != _failed)
            ...file(
              'tasks',
              NotificationSources.assignedTasks(
                answers[1],
                userId: profile.userId,
              ),
            ),
          if (answers[2] != _failed && answers[2] != _skipped)
            ...file(
              'attendance',
              NotificationSources.companyAttendance(
                answers[2],
                ownId: profile.isCompanyAccount ? null : profile.userId,
                now: now,
              ),
              keep: (String key) => _isRecentAttendance(key, now),
            ),
          if (_answered(answers[3]))
            ...file(
              'completed',
              NotificationSources.completedTasks(
                answers[3],
                userId: profile.userId,
              ),
            ),
          if (_answered(answers[4]))
            ...file(
              'notes',
              NotificationSources.incomingNotes(
                answers[4],
                userId: profile.userId,
              ),
            ),
          if (_answered(answers[5]))
            ...file(
              'protocols',
              NotificationSources.protocols(answers[5], userId: profile.userId),
            ),
        ]..sort(
          (AppNotification a, AppNotification b) =>
              a.createdAt.compareTo(b.createdAt),
        );

    final List<AppNotification> inbox = listed(state.inbox, found, fresh);
    state.inbox
      ..clear()
      ..addAll(inbox);
    if (foreground) state.foregroundBeat = now;
    await _store.save(state);

    return NotificationSyncResult(fresh: fresh, unread: state.unread);
  }

  /// Marks everything read — the user has the app open in front of them.
  /// Returns the new badge count, which is 0.
  Future<int> markAllRead() async {
    final NotificationState? state = await _store.load();
    if (state == null) return 0;
    if (state.unread == 0) return 0;
    final List<AppNotification> read = <AppNotification>[
      for (final AppNotification n in state.inbox) n.read ? n : n.markedRead(),
    ];
    state.inbox
      ..clear()
      ..addAll(read);
    await _store.save(state);
    return 0;
  }

  /// The inbox after a check: what it held, plus every row the sources
  /// answered with that it did not, newest first.
  ///
  /// Only [fresh] rows — the ones a banner is about to announce — come in
  /// unread. The rest are listed already read: a source's first answer, a
  /// row read on the website, and, on a phone that was filing silently before
  /// the home screen listed the inbox, everything that went by unlisted. They
  /// belong in the list, not on the badge.
  ///
  /// A row already listed keeps its own read state. Past
  /// [NotificationState.inboxLimit], the oldest read rows go first; an unread
  /// one is never dropped while a read one is left to drop.
  @visibleForTesting
  static List<AppNotification> listed(
    List<AppNotification> inbox,
    List<AppNotification> found,
    List<AppNotification> fresh,
  ) {
    final Set<String> news = <String>{
      for (final AppNotification n in fresh) n.key,
    };
    final Map<String, AppNotification> byKey = <String, AppNotification>{
      for (final AppNotification n in inbox) n.key: n,
    };
    for (final AppNotification n in found) {
      byKey.putIfAbsent(
        n.key,
        () => news.contains(n.key) || n.read ? n : n.markedRead(),
      );
    }
    final List<AppNotification> list = byKey.values.toList()
      ..sort(
        (AppNotification a, AppNotification b) =>
            b.createdAt.compareTo(a.createdAt),
      );
    while (list.length > NotificationState.inboxLimit) {
      final int oldestRead = list.lastIndexWhere((AppNotification n) => n.read);
      list.removeAt(oldestRead < 0 ? list.length - 1 : oldestRead);
    }
    return list;
  }

  /// What [source] has that [state] has not accounted for yet — and accounts
  /// for it.
  ///
  /// A source's very first answer is accounted for and nothing is returned. A
  /// row already marked read (on the website, say) is accounted for without
  /// being shown. [keep] decides which old keys are still worth remembering;
  /// by default the newest [_seenLimit].
  List<AppNotification> _file(
    NotificationState state,
    String source,
    List<AppNotification> candidates, {
    bool Function(String key)? keep,
  }) {
    final List<String>? known = state.seen[source];
    final Set<String> knownSet = <String>{...?known};
    final List<AppNotification> fresh = <AppNotification>[
      if (known != null)
        for (final AppNotification n in candidates)
          if (!knownSet.contains(n.key) && !n.read) n,
    ];

    final List<String> next = <String>[
      ...?known,
      for (final AppNotification n in candidates)
        if (knownSet.add(n.key)) n.key,
    ];
    final Iterable<String> kept = keep == null
        ? next.skip(next.length > _seenLimit ? next.length - _seenLimit : 0)
        : next.where(keep);
    state.seen[source] = kept.toList();
    return fresh;
  }

  /// An attendance key is only worth remembering while the server can still
  /// return it — `days=1` reaches back a day — plus a day of slack for a
  /// phone whose clock disagrees with Baku's.
  static bool _isRecentAttendance(String key, DateTime now) {
    // att:{id}:{in|out}:{YYYY-MM-DD HH:MM}
    final List<String> parts = key.split(':');
    if (parts.length < 4) return false;
    final DateTime? day = DateTime.tryParse(parts[3].split(' ').first);
    if (day == null) return false;
    final DateTime today = DateTime(now.year, now.month, now.day);
    return !day.isBefore(today.subtract(const Duration(days: 2)));
  }

  Future<Object?> _ask(String endpoint, Map<String, String> query) async {
    try {
      return await _client.get(endpoint, query: query);
    } on ApiException {
      return _failed;
    }
  }

  static bool _answered(Object? answer) =>
      answer != _failed && answer != _skipped;

  /// A source that did not answer. Nothing is filed for it, so its rows are
  /// still new when it answers next time.
  static const Object _failed = _Marker('failed');

  /// A source not asked this time: attendance, for anyone but an owner, or
  /// a slow source between its turns. Nothing is filed for it.
  static const Object _skipped = _Marker('skipped');
}

class _Marker {
  const _Marker(this.name);

  final String name;

  @override
  String toString() => name;
}
