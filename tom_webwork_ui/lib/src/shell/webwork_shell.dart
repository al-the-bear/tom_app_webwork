import 'dart:async';

import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';

import '../ai/ai_install_dialog.dart';
import '../collaboration/annotation_controller.dart';
import '../collaboration/annotation_indicator.dart';
import '../controller/workspace_controller.dart';
import '../lifecycle/close_flow.dart';
import '../lifecycle/save_flow.dart';
import 'app_state.dart';
import 'desktop_shell.dart';
import 'phone_shell.dart';

/// The root Webwork shell (spec_app_shell §1.1): picks the desktop/tablet or
/// phone layout by the **shortest window side** against the 600-lp breakpoint,
/// so a rotated tablet stays on the desktop shell but a phone (either
/// orientation) gets the phone shell.
///
/// Provide the [WebworkAppState] with [WebworkAppScope] above this widget (the
/// standalone app host does this in `main`).
///
/// Stateful for one reason: it is the shell's only permanent widget, so it is
/// the one place that can raise a dialog for something that failed *between*
/// frames. D11 §5 requires an unopenable collaboration store to be reported
/// rather than silently swapped for the other backend, and the failure happens
/// inside an async open the user did not initiate from a button — there is no
/// call site with a `BuildContext` to raise it from.
///
/// The D13 §8 AI unavailability notice arrives the same way and is surfaced
/// here for the same reason: a transport drops while nobody is looking at it.
/// It is a *snack bar* rather than a dialog because the two failures differ in
/// what they ask of the user — an unopenable annotation store means work is
/// not being saved and must be acknowledged, whereas an unreachable model
/// means an affordance has quietly disabled itself, which is worth saying once
/// and never worth blocking on.
class WebworkShell extends StatefulWidget {
  const WebworkShell({super.key, this.guardsExit = true});

  /// Whether the shell answers the platform's exit request with D4 §4.5's
  /// exit guard. True where Webwork is the app; false where a host asks one
  /// question for everything it shows (Tom Forge's quit, to which the Webwork
  /// application answers through its lifecycle's `closing`), so the user is
  /// not asked twice.
  final bool guardsExit;

  @override
  State<WebworkShell> createState() => _WebworkShellState();
}

class _WebworkShellState extends State<WebworkShell> {
  WebworkAppState? _app;

  /// True while a dialog is on screen, so the listener does not stack a second
  /// one behind it. `reportWebworkAnnotationErrors` drains the whole queue, so
  /// re-entering while it runs would show every error twice.
  bool _reporting = false;

  /// D4 §4.5's exit guard, asked by the platform before the app quits.
  ///
  /// Here because this is the shell's one permanent widget and the prompts
  /// need a navigator. Desktop platforms route a quit request through it; a
  /// browser tab has no exit request to intercept, so there it is inert.
  late final AppLifecycleListener _exit =
      AppLifecycleListener(onExitRequested: _onExitRequested);

  /// A second quit request while the first one's prompts are open is answered
  /// "not now": the first request is the one the user is answering.
  bool _exiting = false;

  Future<AppExitResponse> _onExitRequested() async {
    if (!widget.guardsExit) return AppExitResponse.exit;
    if (_exiting || !mounted) return AppExitResponse.cancel;
    _exiting = true;
    try {
      return await runWebworkExitGuard(context)
          ? AppExitResponse.exit
          : AppExitResponse.cancel;
    } finally {
      _exiting = false;
    }
  }

  @override
  void initState() {
    super.initState();
    _exit; // Registered for the widget's whole life.
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = WebworkAppState.of(context);
    if (identical(app, _app)) return;
    _app?.annotations?.removeListener(_onAnnotationsChanged);
    _app?.ai.removeListener(_onAiChanged);
    _app?.scripts.removeListener(_onScriptsChanged);
    _app?.removeListener(_onAppChanged);
    _app = app;
    app.annotations?.addListener(_onAnnotationsChanged);
    app.ai.addListener(_onAiChanged);
    app.scripts.addListener(_onScriptsChanged);
    app.addListener(_onAppChanged);
    // A notice can arrive before this widget first mounts — the selector probes
    // its transports at start-up, and start-up is exactly when none is
    // reachable. Draining once here is what makes "the shell shows it" true of
    // the whole session rather than only of its second half.
    _onAiChanged();
    // The same hazard on the annotation side: a folder retained before the
    // shell was inserted notified a listener that did not exist yet, and its
    // §4.1 warning would sit in the controller forever. Only the notices are
    // drained here, not `_onAnnotationsChanged` wholesale — an *error* opens a
    // modal, and raising one out of `didChangeDependencies` would build a route
    // while the tree that owns the navigator is still resolving dependencies.
    final annotations = app.annotations;
    if (annotations != null) _showAnnotationNotices(annotations);
    // And the composition root's own queue, for the same reason: the D3 §1.4
    // bootstrap runs before the first frame, so a settings container that would
    // not open is reported to a shell that does not exist yet.
    _onAppChanged();
  }

  /// Surfaces whatever the composition root reported, then consumes it.
  ///
  /// The root logs its own event (the notice carries both halves), so this is
  /// the *showing* half only — and consuming on display is what makes "once per
  /// launch" hold across rebuilds rather than per frame.
  void _onAppChanged() {
    final app = _app;
    if (app == null || app.notices.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger == null) return;
      for (final notice in app.takeNotices()) {
        tomShowNotice(
          messenger,
          kind: 'app:${notice.operation}',
          message: notice.message,
          key: const Key('webwork-app-notice'),
        );
      }
    });
  }

  /// Reports whatever the controller could not open.
  ///
  /// Driven by the controller's own notification rather than by the open call,
  /// because a folder is opened once for many documents (D11 §1.1) and the
  /// document that triggered the open is not necessarily the one still on
  /// screen when it fails.
  void _onAnnotationsChanged() {
    final controller = _app?.annotations;
    if (controller == null) return;
    _showAnnotationNotices(controller);
    if (_reporting || controller.errors.isEmpty) return;
    _reporting = true;
    // Deferred to the next frame: this runs inside `notifyListeners`, and
    // `showDialog` during a notification would build a route while the widget
    // tree that owns the navigator is still being told about the change.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (mounted) await reportWebworkAnnotationErrors(context, controller);
      } finally {
        _reporting = false;
      }
    });
  }

  /// Surfaces the D11 §4.1 discovery warnings, then consumes them.
  ///
  /// A snack bar rather than the dialog `errors` gets, because the store
  /// *opened*: a folder holding both collaboration files is readable, and one
  /// of the two is being ignored. That is worth saying once and not worth
  /// blocking on. Consumed on display for the reason the AI notice is —
  /// a warning re-raised on every rebuild is one a user learns to dismiss
  /// unread.
  void _showAnnotationNotices(WebworkAnnotationController controller) {
    if (controller.notices.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger == null) return;
      for (final notice in controller.takeNotices()) {
        tomShowNotice(
          messenger,
          kind: 'annotation:${notice.message}',
          message: notice.message,
          key: const Key('webwork-annotation-notice'),
        );
      }
    });
  }

  /// Surfaces the outstanding D13 §8 notice, then consumes it.
  ///
  /// Consuming it *here* is what makes "once per episode" hold across
  /// rebuilds: the selector already collapses an unavailability episode to a
  /// single notice, so the only way to show one twice is to keep re-reading a
  /// value nobody cleared. Clearing on display leaves the controller with
  /// nothing to re-offer.
  void _onAiChanged() {
    final ai = _app?.ai;
    final message = ai?.pendingNotice;
    if (ai == null || message == null) return;
    // Same deferral as `_onAnnotationsChanged`, and additionally because this
    // is called from `didChangeDependencies`, where the messenger's own tree is
    // still building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ai.pendingNotice != message) return;
      tomShowNotice(
          ScaffoldMessenger.maybeOf(context),
          kind: 'ai',
          message: message,
          key: const Key('webwork-ai-notice'),
          // Times out although it carries Install: the status line's AI
          // indicator offers Install for as long as the server is missing,
          // and a notice that stays covers that line.
          // woneqr26: the one shut gate the app can open itself — the AI
          // server is not installed — offers that action beside the sentence.
          // The dialog it opens says what Install downloads before anything
          // is downloaded.
          action: ai.needsServerInstall
              ? SnackBarAction(
                  key: const Key('webwork-ai-notice-install'),
                  label: 'Install…',
                  onPressed: () => showWebworkAiInstallDialog(context, ai),
                )
              : null,
      );
      ai.clearNotice();
    });
  }

  /// Surfaces the outstanding D33 §5 refusal, then consumes it.
  ///
  /// Consumed on display for the reason the AI notice is: a refusal re-raised
  /// on every rebuild is one a user learns to dismiss unread. The controller
  /// also *logs* it (D3 §7.1), which is what keeps a refusal that happened
  /// while nobody was watching from vanishing with the snack bar.
  void _onScriptsChanged() {
    final scripts = _app?.scripts;
    final message = scripts?.pendingNotice;
    if (scripts == null || message == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || scripts.pendingNotice != message) return;
      tomShowNotice(
        ScaffoldMessenger.maybeOf(context),
        kind: 'script',
        message: message,
        key: const Key('webwork-script-notice'),
      );
      scripts.clearNotice();
    });
  }

  @override
  void dispose() {
    _app?.annotations?.removeListener(_onAnnotationsChanged);
    _app?.ai.removeListener(_onAiChanged);
    _app?.scripts.removeListener(_onScriptsChanged);
    _app?.removeListener(_onAppChanged);
    _exit.dispose();
    super.dispose();
  }

  /// Runs [act] against the active tab's document, if there is one.
  ///
  /// The shortcut and the icon-bar button reach the same method on the same
  /// history; the keyboard is not a second undo path, only a second way to ask
  /// for the one that exists.
  void _reverseActive(Future<void> Function(WebworkAppState, String) act,
      {required bool redo}) {
    final app = _app;
    if (app == null) return;
    // D36 §6.4: the active tab's history, whatever its kind.
    final item = app.workspace.activeItem;
    final host = app.workspaceHost;
    if (item is WebworkFileTab && host != null) {
      unawaited(redo ? host.redo(context, item) : host.undo(context, item));
      return;
    }
    final tab = app.workspace.activeTab;
    if (tab == null) return;
    unawaited(act(app, tab.documentLocator));
  }

  /// D36 §6.2: Ctrl/Cmd-S saves the active tab, document or file.
  void _saveActive() {
    if (_app == null) return;
    unawaited(runWebworkSave(context));
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
        // The D2 §7 history is reachable by keyboard, not only from the icon
        // bar: an undo a user has to aim at with a mouse is one they will not
        // use, and D32 §4.3.2's "a permission narrowing you cannot take back"
        // is exactly the case where they are already unsettled. Both platform
        // conventions are bound, because the shell is one build across macOS,
        // Linux, Windows and web — and both redo spellings, since Ctrl-Y and
        // Ctrl/Cmd-Shift-Z each own a platform.
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true):
              () => _reverseActive((a, l) => a.undo(l), redo: false),
          const SingleActivator(LogicalKeyboardKey.keyZ, meta: true):
              () => _reverseActive((a, l) => a.undo(l), redo: false),
          const SingleActivator(LogicalKeyboardKey.keyZ,
                  control: true, shift: true):
              () => _reverseActive((a, l) => a.redo(l), redo: true),
          const SingleActivator(LogicalKeyboardKey.keyZ,
                  meta: true, shift: true):
              () => _reverseActive((a, l) => a.redo(l), redo: true),
          const SingleActivator(LogicalKeyboardKey.keyY, control: true):
              () => _reverseActive((a, l) => a.redo(l), redo: true),
          const SingleActivator(LogicalKeyboardKey.keyS, control: true):
              _saveActive,
          const SingleActivator(LogicalKeyboardKey.keyS, meta: true):
              _saveActive,
        },
        child: Focus(
          autofocus: true,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = Size(constraints.maxWidth, constraints.maxHeight);
              return switch (webworkLayoutModeFor(size)) {
                WebworkLayoutMode.desktop => const WebworkDesktopShell(),
                WebworkLayoutMode.phone => const WebworkPhoneShell(),
              };
            },
          ),
        ),
      );
}
