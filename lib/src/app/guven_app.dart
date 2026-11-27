import 'dart:async';

import 'package:flutter/material.dart';

import '../features/auth/application/session_controller.dart';
import '../features/auth/domain/auth_user.dart';
import '../features/auth/presentation/auth_flow_shell.dart';
import '../features/notifications/application/notification_controller.dart';
import '../features/passcode/application/passcode_controller.dart';
import '../features/passcode/presentation/app_lock_gate.dart';
import '../features/shell/presentation/main_shell.dart';
import '../shared/glass/glass_backdrop.dart';
import 'app_theme.dart';

class GuvenApp extends StatefulWidget {
  const GuvenApp({super.key});

  @override
  State<GuvenApp> createState() => _GuvenAppState();
}

class _GuvenAppState extends State<GuvenApp> {
  /// Created here and never replaced: it owns the token store and the API
  /// client, so its lifetime is the app's.
  late final SessionController _session = SessionController()..restore();

  /// The app's own passcode lock. Read from the keystore alongside the
  /// session, so the lock can be up before `/auth/me` has even answered.
  late final PasscodeController _passcode = PasscodeController()..load();

  /// Notifications on the phone — banners, the shade, the number on the
  /// icon — for the account the session holds.
  late final NotificationController _notifications = NotificationController(
    session: _session,
  );

  SessionStatus? _status;

  @override
  void initState() {
    super.initState();
    _session.addListener(_onSession);
    unawaited(_notifications.start());
  }

  /// Keeps the lock in step with the session: a session that ends takes its
  /// passcode with it (the next sign-in starts at "Xoş Gəldiniz" again), and
  /// the greeting's name follows the account.
  void _onSession() {
    final SessionStatus status = _session.status;
    if (status == SessionStatus.signedOut && _status != status) {
      _passcode.forget();
    }
    _status = status;
    final AuthUser? user = _session.user;
    if (user != null) {
      final String name = user.greetingName;
      _passcode.rememberName(name == 'İstifadəçi' ? null : name);
    }
  }

  @override
  void dispose() {
    _session.removeListener(_onSession);
    _notifications.dispose();
    _session.dispose();
    _passcode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SessionScope(
      controller: _session,
      child: PasscodeScope(
        controller: _passcode,
        child: MaterialApp(
          title: 'Güvən Mobile',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme(),
          // The lock goes above the navigator, so nothing pushed inside the
          // app can ever be drawn over it.
          builder: (BuildContext context, Widget? child) => _clampTextScale(
            context,
            AppLockGate(
              // What a panel, menu or prompt photographs as it opens, so its
              // glass can show the screen it opened over, blurred once.
              child: GlassScreenBoundary(
                child: child ?? const SizedBox.shrink(),
              ),
            ),
          ),
          home: _RootFlow(notifications: _notifications),
        ),
      ),
    );
  }
}

/// Bounds the system font scale for the whole app.
///
/// Every surface here is a fixed-height glass shape sized against a phone
/// canvas: a pill, a lens, a bar. Left unbounded, a phone set to 200% type —
/// which Android 14 and One UI both reach, and which One UI applies
/// non-linearly, so the same setting is a different multiplier per device —
/// pushes text straight out of those shapes.
///
/// This one clamp replaces the `TextScaler.noScaling` that used to be written
/// on individual `Text` widgets. Pinning them one at a time meant a screen was
/// only ever as robust as its least-recently-edited label: the two that were
/// missed — the GF44 paragraph and the welcome headline — grew while the
/// widgets around them stayed put, which is what drove them into each other.
/// Bounding it once, here, cannot be forgotten on the next label added, and it
/// keeps 20% of real accessibility headroom instead of refusing the setting
/// outright.
Widget _clampTextScale(BuildContext context, Widget? child) {
  final MediaQueryData query = MediaQuery.of(context);
  return MediaQuery(
    data: query.copyWith(
      textScaler: query.textScaler.clamp(
        minScaleFactor: 1,
        maxScaleFactor: 1.2,
      ),
    ),
    child: child ?? const SizedBox.shrink(),
  );
}

/// Swaps the pre-login flow for the signed-in shell.
///
/// A swap rather than a route push, because the two are whole worlds: the auth
/// flow owns a looping video backdrop and its own nested navigator, the shell
/// owns the tab stack. Pushing one over the other would leave the video
/// decoding behind the dashboard for the rest of the session.
///
/// The swap is covered by a scrim that wipes off, and **not** by an
/// [AnimatedSwitcher]: its cross-fade is an [Opacity], an opacity layer is a
/// `saveLayer`, and a backdrop-sampling glass surface inside one has no
/// backdrop left to sample — the incoming shell's surfaces would cross-fade
/// in black.
/// A scrim painted as a sibling *above* the tree tints the same pixels without
/// ever wrapping them.
class _RootFlow extends StatefulWidget {
  const _RootFlow({required this.notifications});

  /// Told when the signed-in shell is on screen and unlocked — which is when
  /// what has been notified counts as seen.
  final NotificationController notifications;

  @override
  State<_RootFlow> createState() => _RootFlowState();
}

class _RootFlowState extends State<_RootFlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _wipe = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 460),
    value: 1,
  )..reverse();

  _World? _shown;

  /// Whether the passcode lock hid this flow on the previous frame. A world
  /// swapped while the lock covered it needs no wipe — nobody saw it.
  bool _wasCovered = false;

  _World _world(SessionStatus status, AppLockState lock) => switch (status) {
    SessionStatus.restoring => _World.blank,
    SessionStatus.signedOut => _World.auth,
    // Just signed in: the lock is still fading in over the login card.
    SessionStatus.signedIn => lock.holdAuth ? _World.auth : _World.shell,
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AppLockState lock = AppLockScope.of(context);
    final _World world = _world(SessionScope.of(context).status, lock);
    final bool hidden = lock.covered || lock.holdAuth || _wasCovered;
    if (_shown != null && _shown != world && !hidden) {
      // The new world is built underneath in the same frame; the scrim goes
      // straight back to opaque over it and then pulls off.
      _wipe.value = 1;
      _wipe.reverse();
    }
    _shown = world;
    _wasCovered = lock.covered || lock.holdAuth;
    widget.notifications.setShellActive(
      world == _World.shell && lock.shellActive,
    );
  }

  @override
  void dispose() {
    _wipe.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppLockState lock = AppLockScope.of(context);

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        switch (_world(SessionScope.of(context).status, lock)) {
          // The keystore read is fast enough that a spinner would only flash;
          // the platform launch screen is still up underneath.
          _World.blank => const ColoredBox(color: _scrimColor),
          _World.auth => const AuthFlowShell(),
          // Under the lock the shell is built and loading, but neither
          // painted nor ticking — it is the reveal that brings it on.
          _World.shell => Offstage(
            offstage: lock.covered,
            child: TickerMode(
              enabled: !lock.covered,
              child: MainShell(
                active: lock.shellActive,
                notifications: widget.notifications,
              ),
            ),
          ),
        },
        AnimatedBuilder(
          animation: _wipe,
          builder: (BuildContext context, _) {
            final double t = Curves.easeOut.transform(_wipe.value);
            if (t <= 0.01) return const SizedBox.shrink();
            return IgnorePointer(
              // The alpha is animated on the colour itself. Wrapping this in
              // an `Opacity` would reintroduce exactly the layer the scrim
              // exists to avoid.
              child: ColoredBox(color: _scrimColor.withValues(alpha: t)),
            );
          },
        ),
      ],
    );
  }
}

enum _World { blank, auth, shell }

/// The pale ground both worlds sit on, and what the swap wipes through.
const Color _scrimColor = Color(0xFFF2F7FE);
