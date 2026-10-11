/// The grid's style, taken from the theme it is drawn under.
///
/// `PlutoGridConfiguration()` keeps PlutoGrid's own light style — white cells
/// — whatever the app's theme, while the cell renderers inherit the theme's
/// body text colour. Under the dark theme that is light grey on white, and a
/// sheet with values looked empty (the user's report of 2026-10-11,
/// wonetesta2). Every surface, border and text colour here comes from the
/// [ColorScheme], so the grid follows the app's theme in both brightnesses
/// and the renderers' inherited colour is always drawn on a matching surface.
library;

import 'package:flutter/material.dart';
import 'package:pluto_grid/pluto_grid.dart';

/// The grid style for [theme].
PlutoGridStyleConfig webworkSheetGridStyle(ThemeData theme) {
  final scheme = theme.colorScheme;
  final text = theme.textTheme.bodyMedium!.copyWith(
    fontSize: 14,
    color: scheme.onSurface,
  );
  return PlutoGridStyleConfig(
    gridBackgroundColor: scheme.surface,
    rowColor: scheme.surface,
    activatedColor: scheme.primaryContainer.withValues(alpha: 0.35),
    checkedColor: scheme.primaryContainer.withValues(alpha: 0.2),
    cellColorInEditState: scheme.surfaceContainerHighest,
    cellColorInReadOnlyState: scheme.surfaceContainerLow,
    dragTargetColumnColor: scheme.surfaceContainerHigh,
    iconColor: scheme.onSurfaceVariant,
    disabledIconColor: scheme.onSurface.withValues(alpha: 0.38),
    menuBackgroundColor: scheme.surfaceContainer,
    gridBorderColor: scheme.outlineVariant,
    borderColor: scheme.outlineVariant,
    activatedBorderColor: scheme.primary,
    inactivatedBorderColor: scheme.outline,
    columnTextStyle: text.copyWith(fontWeight: FontWeight.w600),
    cellTextStyle: text,
  );
}
