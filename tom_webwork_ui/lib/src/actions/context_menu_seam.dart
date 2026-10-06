// Not `context_menu_host.dart`: `flutter test --platform chrome` serves its own test
// host for any module path containing `host.dart.js`
// (flutter_tools `flutter_web_platform.dart`), so a library whose file name
// ends in `host.dart` loads as the harness and every importer reads
// `undefined` (woneqrc5; `tom_webwork_web/test/woneqrc5_no_host_dart_libraries_test.dart`).
/// The seam through which a host draws Webwork's context menus (D12 §3.3).
///
/// The standalone app's bodies and Explorer draw their own menus. A host
/// that owns the menu surface — Forge, whose shell draws every module's
/// context-menu contributions — sets [WebworkAppState.contextMenuHost], and
/// every Webwork surface that would open a menu hands it a
/// [WebworkContextMenuRequest] instead: the focus the menu is for, where it
/// was asked for, and the commands only that surface can perform. The host
/// draws the shared `webwork.*` entries applicable at the focus from the
/// action table, then those commands.
library;

import 'package:flutter/widgets.dart';

import '../content/content_view_registry.dart';
import 'action_focus.dart';

/// A context menu a Webwork surface asks its host to draw.
class WebworkContextMenuRequest {
  const WebworkContextMenuRequest({
    required this.context,
    required this.focus,
    required this.at,
    this.own = const [],
  });

  /// A context inside the rendering the menu was asked from — where a flow's
  /// dialogs are shown from.
  final BuildContext context;

  /// Where the menu acts: the Explorer row, the grid cell, the board card.
  final WebworkActionFocus focus;

  /// Global position of the pointer, or the centre of a long-pressed row.
  final Offset at;

  /// The surface's own commands, after the shared entries. One whose id is a
  /// shared action's is the body's performance of that action; a host that
  /// draws the shared entry from the table draws it once.
  final List<WebworkFrameCommand> own;
}

/// Draws [request]'s menu and runs what the user chose; answers whether it
/// drew it. False — no host surface is on screen to draw on — and the
/// surface draws its own menu, as it does with no host at all.
typedef WebworkContextMenuHost =
    Future<bool> Function(WebworkContextMenuRequest request);

/// A body asks for its context menu: the unit under the pointer, the position,
/// and the body's own commands there — `WebworkContentViewContext
/// .onContextMenu`. The shell completes the focus with the tab's section and
/// hands it to the host; false when nothing drew it, and the body draws its
/// own.
typedef WebworkBodyContextMenu =
    Future<bool> Function(
      WebworkBodyFocus focus,
      Offset at,
      List<WebworkFrameCommand> own,
    );
