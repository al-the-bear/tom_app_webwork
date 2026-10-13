/// D4 §5: every settings field states its scope — "this device" or "synced" —
/// and a device value shadowing a user value carries an override badge.
///
/// **The tab states the scope, and the heading shows it.** A section does not
/// know which tab it is on: the Settings panel wraps each tab in a
/// [WebworkSettingsScopeTag] and every section heading reads it, so a group
/// moved between tabs cannot keep saying the wrong scope. Each field sits
/// under exactly one heading, so the heading's tag is the field's label.
library;

import 'package:flutter/material.dart';

/// The two D3 §1.1 scopes a setting can live in.
/// How many lines a settings field's help text may take: enough that it is
/// never cut, at any page width or text scale the shell allows.
const int webworkSettingsHelpLines = 12;

enum WebworkSettingsScope {
  /// `device.webwork.yaml` — this machine only, never synced.
  device,

  /// `settings.webwork.kdbx` — follows the user between devices.
  synced;

  /// The words a field is labelled with.
  String get label => switch (this) {
    device => 'this device',
    synced => 'synced',
  };
}

/// States the scope of every settings heading below it.
class WebworkSettingsScopeTag extends InheritedWidget {
  final WebworkSettingsScope scope;

  const WebworkSettingsScopeTag({
    super.key,
    required this.scope,
    required super.child,
  });

  /// The scope stated above [context], or null outside a settings tab — a
  /// section mounted on its own (a test, a dialog) shows no tag rather than a
  /// guessed one.
  static WebworkSettingsScope? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<WebworkSettingsScopeTag>()
      ?.scope;

  @override
  bool updateShouldNotify(WebworkSettingsScopeTag oldWidget) =>
      oldWidget.scope != scope;
}

/// A settings section's heading: its title and the scope it is kept in.
///
/// The tag's key is `webwork-settings-scope-<scope>`, so a test can ask what
/// a section says without matching prose.
class WebworkSettingsHeading extends StatelessWidget {
  final String title;

  /// Anything the section puts at the heading's end — a rescan button, a
  /// progress indicator.
  final Widget? trailing;

  /// Around the heading; the sections' own 12-point inset by default.
  final EdgeInsetsGeometry padding;

  const WebworkSettingsHeading(
    this.title, {
    super.key,
    this.trailing,
    this.padding = const EdgeInsets.symmetric(horizontal: 12),
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scope = WebworkSettingsScopeTag.of(context);
    return Padding(
      padding: padding,
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    title,
                    style: theme.textTheme.labelLarge,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (scope != null) ...[
                  const SizedBox(width: 8),
                  // Flexible like the title: in a 320 px panel at double
                  // text scale the tag alone was wider than the row's half
                  // (woneqrc7). It ellipsizes before the row overflows.
                  Flexible(
                    child: _Tag(
                      key: Key('webwork-settings-scope-${scope.name}'),
                      text: scope.label,
                      icon: scope == WebworkSettingsScope.synced
                          ? Icons.sync
                          : Icons.computer_outlined,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// "⚑ device": a device value is shadowing a user value here (D3 §1.1, D4 §5).
///
/// Shown on **both** sides of the pair — on the device field that overrides
/// and on the synced field that is overridden — because the person looking at
/// the synced field is the one who will otherwise wonder why changing it does
/// nothing on this machine.
class WebworkSettingsOverrideBadge extends StatelessWidget {
  /// What is overridden, said in full for the tooltip.
  final String explanation;

  const WebworkSettingsOverrideBadge({super.key, required this.explanation});

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.tertiary;
    return Tooltip(
      message: explanation,
      child: _Tag(text: 'device', icon: Icons.flag_outlined, color: color),
    );
  }
}

class _Tag extends StatelessWidget {
  final String text;
  final IconData icon;
  final Color color;

  const _Tag({
    super.key,
    required this.text,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      border: Border.all(color: color),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 11, color: color),
        const SizedBox(width: 3),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: color),
          ),
        ),
      ],
    ),
  );
}
