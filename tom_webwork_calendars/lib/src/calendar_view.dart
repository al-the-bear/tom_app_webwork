import 'package:flutter/material.dart';
import 'package:table_calendar/table_calendar.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';

import 'event_index.dart';

/// The Webwork calendar: a [TableCalendar] over the aggregated event index
/// (§5.3 calendar sections + §6.1 sidecar-collaboration appointments), with
/// day/week/month navigation and the C4/o overlay-editor pattern — selecting
/// an event opens its section in an overlay rendered by Webwork's own
/// section renderer, returning to the calendar on close.
class WebworkCalendarView extends StatefulWidget {
  const WebworkCalendarView({
    super.key,
    required this.index,
    required this.resolver,
    this.onOpenSection,
    this.initialFocusedDay,
  });

  final WebworkEventIndex index;

  /// Resolves the section an event belongs to (same resolver contract used
  /// by embeds everywhere else).
  final WebworkSectionResolver resolver;

  /// Invoked when an event's section is opened (in addition to the overlay).
  final void Function(WebworkSection section, WebworkCalendarEvent event)?
      onOpenSection;

  final DateTime? initialFocusedDay;

  @override
  State<WebworkCalendarView> createState() => WebworkCalendarViewState();
}

class WebworkCalendarViewState extends State<WebworkCalendarView> {
  static final DateTime _firstDay = DateTime.utc(2000, 1, 1);
  static final DateTime _lastDay = DateTime.utc(2100, 12, 31);

  late DateTime _focusedDay;
  DateTime? _selectedDay;
  CalendarFormat _calendarFormat = CalendarFormat.month;

  /// Test hooks: the current navigation state.
  CalendarFormat get calendarFormat => _calendarFormat;
  DateTime get focusedDay => _focusedDay;
  DateTime? get selectedDay => _selectedDay;

  @override
  void initState() {
    super.initState();
    _focusedDay = widget.initialFocusedDay?.toUtc() ?? DateTime.now().toUtc();
    _selectedDay = _focusedDay;
  }

  /// Opens [event]'s section: fires [WebworkCalendarView.onOpenSection] and
  /// shows the overlay editor (the section rendered in place over the
  /// calendar; closing returns to the calendar unchanged).
  void openEvent(WebworkCalendarEvent event) {
    final section =
        widget.resolver(WebworkRef(sectionId: event.sectionId));
    if (section == null) return;
    widget.onOpenSection?.call(section, event);
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        key: ValueKey('overlay-${event.appointment.id}'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              WebworkSectionView(
                section: section,
                depth: 1,
                resolver: widget.resolver,
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  key: const ValueKey('overlay-close'),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Close'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _formatButton(CalendarFormat format, String label) {
    return TextButton(
      key: ValueKey('format-${format.name}'),
      onPressed: () => setState(() => _calendarFormat = format),
      child: Text(
        label,
        style: TextStyle(
          fontWeight: _calendarFormat == format
              ? FontWeight.bold
              : FontWeight.normal,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dayEvents =
        _selectedDay == null ? const <WebworkCalendarEvent>[] : widget.index.eventsOn(_selectedDay!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            _formatButton(CalendarFormat.month, 'Month'),
            _formatButton(CalendarFormat.twoWeeks, '2 Weeks'),
            _formatButton(CalendarFormat.week, 'Week'),
          ],
        ),
        TableCalendar<WebworkCalendarEvent>(
          firstDay: _firstDay,
          lastDay: _lastDay,
          focusedDay: _focusedDay,
          calendarFormat: _calendarFormat,
          headerStyle: const HeaderStyle(formatButtonVisible: false),
          selectedDayPredicate: (day) => isSameDay(_selectedDay, day),
          eventLoader: widget.index.eventsOn,
          onDaySelected: (selectedDay, focusedDay) => setState(() {
            _selectedDay = selectedDay;
            _focusedDay = focusedDay;
          }),
          onFormatChanged: (format) =>
              setState(() => _calendarFormat = format),
          onPageChanged: (focusedDay) => _focusedDay = focusedDay,
        ),
        // The selected day's event list — the "day view" of the navigation
        // trio; tapping an event opens its section (overlay pattern).
        Expanded(
          child: ListView(
            children: [
              for (final event in dayEvents)
                ListTile(
                  key: event.key,
                  dense: true,
                  leading: Icon(
                    event.source == WebworkEventSource.collaboration
                        ? Icons.people_outline
                        : Icons.event,
                  ),
                  title: Text(event.appointment.title),
                  subtitle: Text(_when(event.appointment)),
                  onTap: () => openEvent(event),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// The day-list "when" line. All-day appointments are timezone-free
  /// calendar dates (D9 §3.3) and their stored `end` is the **inclusive**
  /// last day, so a one-day event reads as a single date.
  static String _when(WebworkAppointment a) {
    if (!a.allDay) {
      return '${WebworkAppointment.encodeTime(a.start)}'
          ' – ${WebworkAppointment.encodeTime(a.end)}';
    }
    final from = WebworkAppointment.encodeDate(a.start);
    final to = WebworkAppointment.encodeDate(a.end);
    return from == to ? '$from (all day)' : '$from – $to (all day)';
  }
}
