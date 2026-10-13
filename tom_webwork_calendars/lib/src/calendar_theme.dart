/// table_calendar's styles taken from the theme (wonetestb4).
///
/// table_calendar ships fixed light-theme greys and indigos: outside days in
/// `#AEAEAE` (2.3:1 on white), weekend days in `#5A5A5A` and the weekday row
/// in `#4F4F4F` (both under 3:1 on the dark surface), white on `#9FA8DA` for
/// today (2.2:1), and near-black `#263238` markers. Every colour here is the
/// colour scheme's, chosen for AA contrast on the surface the grid sits on.
library;

import 'package:flutter/material.dart';
import 'package:table_calendar/table_calendar.dart';

/// The calendar grid's day styles for [theme].
CalendarStyle webworkCalendarStyle(ThemeData theme) {
  final scheme = theme.colorScheme;
  final day = TextStyle(color: scheme.onSurface);
  return CalendarStyle(
    defaultTextStyle: day,
    weekendTextStyle: day,
    // Outside the month: the secondary text colour, still readable.
    outsideTextStyle: TextStyle(color: scheme.onSurfaceVariant),
    disabledTextStyle:
        TextStyle(color: scheme.onSurface.withValues(alpha: 0.38)),
    holidayTextStyle: TextStyle(color: scheme.primary),
    todayTextStyle: TextStyle(color: scheme.onPrimaryContainer, fontSize: 16),
    todayDecoration: BoxDecoration(
      color: scheme.primaryContainer,
      shape: BoxShape.circle,
    ),
    selectedTextStyle: TextStyle(color: scheme.onPrimary, fontSize: 16),
    selectedDecoration: BoxDecoration(
      color: scheme.primary,
      shape: BoxShape.circle,
    ),
    markerDecoration: BoxDecoration(
      color: scheme.primary,
      shape: BoxShape.circle,
    ),
    weekNumberTextStyle:
        TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
  );
}

/// The weekday row's styles for [theme].
DaysOfWeekStyle webworkDaysOfWeekStyle(ThemeData theme) {
  final scheme = theme.colorScheme;
  return DaysOfWeekStyle(
    weekdayStyle: TextStyle(color: scheme.onSurfaceVariant),
    weekendStyle: TextStyle(color: scheme.onSurfaceVariant),
  );
}

/// The header's styles for [theme]: no format button (the view draws its
/// own), title and chevrons in the surface's text colour.
HeaderStyle webworkCalendarHeaderStyle(ThemeData theme) {
  final scheme = theme.colorScheme;
  return HeaderStyle(
    formatButtonVisible: false,
    titleTextStyle: TextStyle(fontSize: 17, color: scheme.onSurface),
    leftChevronIcon: Icon(Icons.chevron_left, color: scheme.onSurface),
    rightChevronIcon: Icon(Icons.chevron_right, color: scheme.onSurface),
  );
}
