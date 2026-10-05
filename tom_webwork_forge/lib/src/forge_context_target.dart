/// How a Webwork focus becomes a Forge context target (D12 §3.3, §4.1).
///
/// Forge draws module context-menu contributions keyed by a **target kind**;
/// Webwork's kinds are its [WebworkFocusKind]s, one Forge kind per kind of
/// place the action table judges against. The target's data is the hosted
/// editor, the focus, and the context the menu was asked from, which is what
/// a contribution's predicate and the generated action's `execute` read.
library;

import 'package:flutter/widgets.dart';
import 'package:tom_forge_core/tom_forge_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'forge_webwork_editor.dart';

/// The Forge target kind for a Webwork focus kind: `webwork.<kind>` —
/// `webwork.treeNode`, `webwork.cell`, `webwork.card`, `webwork.section`.
String webworkForgeTargetKind(WebworkFocusKind kind) => 'webwork.${kind.name}';

/// The data of a Forge context target that stands for a Webwork focus.
class WebworkForgeContextTarget {
  const WebworkForgeContextTarget({
    required this.editor,
    required this.focus,
    required this.context,
  });

  /// The hosted document's editor; its state is what the actions act on.
  final ForgeWebworkEditor editor;

  /// Where the menu acts: the Explorer row, the grid cell, the board card, or
  /// the section with no finer unit.
  final WebworkActionFocus focus;

  /// A context inside the rendering the menu was asked from — the Explorer
  /// row's, the body's. A flow's dialogs are shown from it while it is
  /// mounted, from the editor's own rendering otherwise.
  final BuildContext context;

  /// The context a flow runs from now.
  BuildContext? get flowContext =>
      context.mounted ? context : editor.hostContext;

  /// The Forge target for this focus, with [items] as the surface's own
  /// commands.
  ForgeContextTarget toForgeTarget({
    List<WebworkFrameCommand> own = const [],
  }) =>
      ForgeContextTarget(
        kind: webworkForgeTargetKind(focus.kind),
        data: this,
        items: [
          for (final command in own)
            ForgeContextMenuItem(
              id: command.id,
              label: command.label,
              enabled: command.enabled,
              group: command.group,
              run: command.run,
            ),
        ],
      );

  /// The Webwork target a Forge target carries, or null when it is not one of
  /// Webwork's.
  static WebworkForgeContextTarget? of(ForgeContextTarget target) {
    final data = target.data;
    return data is WebworkForgeContextTarget ? data : null;
  }

  /// The Webwork target the shell passed to an action's `execute`, or null.
  static WebworkForgeContextTarget? fromParameters(
    Map<String, Object> parameters,
  ) {
    final target = parameters[ForgeContextTarget.parameterKey];
    return target is ForgeContextTarget ? of(target) : null;
  }
}
