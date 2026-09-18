import 'package:flutter/material.dart';
import 'package:table_calendar/table_calendar.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:uuid/uuid.dart';

import 'appointment_editor.dart';
import 'event_key.dart';

/// The Webwork calendar: a [TableCalendar] over the aggregated event index
/// (§5.3 calendar sections + §6.1 sidecar-collaboration appointments), with
/// day/week/month navigation and the C4/o overlay-editor pattern — selecting
/// an event opens its section in an overlay rendered by Webwork's own
/// section renderer, returning to the calendar on close.
///
/// Events sourced from a **calendar section** are also editable in place
/// (D9 §7): each day-list row carries an occurrence menu offering the §4.4
/// actions, and the selected day offers "add". Events sourced from the §6.1
/// **collaboration sidecar** are not — they live in the annotation store, not
/// in a section body, and D11 owns writing there.
class WebworkCalendarView extends StatefulWidget {
  const WebworkCalendarView({
    super.key,
    required this.index,
    required this.resolver,
    this.section,
    this.readOnly = false,
    this.onChanged,
    this.newAppointmentId,
    this.onOpenSection,
    this.initialFocusedDay,
  });

  final WebworkEventIndex index;

  /// Resolves the section an event belongs to (same resolver contract used
  /// by embeds everywhere else) — for *opening* an event, which every event
  /// supports.
  final WebworkSectionResolver resolver;

  /// The calendar section this view **writes to**, when it has one.
  ///
  /// Stated rather than inferred from the index. Inferring would make an empty
  /// calendar section — the one that most needs an "add" button — the one
  /// case with no target, and it would make writability depend on what the
  /// resolver happens to reach rather than on what the host handed over.
  /// Null means read-only in practice: the index still renders, and no
  /// affordance writes.
  final WebworkSection? section;

  /// Suppresses every editing affordance — what the D5 §5 merge view's
  /// base/ours/theirs panes hand in.
  final bool readOnly;

  /// Fired after a write, so the host can mark the document dirty.
  final VoidCallback? onChanged;

  /// Mints the UUID for a created or detached appointment.
  ///
  /// Injected rather than called inline so a test can pin the id it asserts
  /// on; production leaves it null and gets `Uuid().v4()`.
  final String Function()? newAppointmentId;

  /// Invoked when an event's section is opened (in addition to the overlay).
  final void Function(WebworkSection section, WebworkCalendarEvent event)?
      onOpenSection;

  final DateTime? initialFocusedDay;

  @override
  State<WebworkCalendarView> createState() => WebworkCalendarViewState();
}

/// What an occurrence menu can do to an event (D9 §4.4).
enum _OccurrenceAction {
  editOccurrence,
  deleteOccurrence,
  editSeries,
  deleteSeries,
}

class WebworkCalendarViewState extends State<WebworkCalendarView> {
  static const _codec = WebworkCalendarCodec();
  static final DateTime _firstDay = DateTime.utc(2000, 1, 1);
  static final DateTime _lastDay = DateTime.utc(2100, 12, 31);

  late DateTime _focusedDay;
  DateTime? _selectedDay;
  CalendarFormat _calendarFormat = CalendarFormat.month;
  late WebworkEventIndex _index;

  /// Test hooks: the current navigation state.
  CalendarFormat get calendarFormat => _calendarFormat;
  DateTime get focusedDay => _focusedDay;
  DateTime? get selectedDay => _selectedDay;

  @override
  void initState() {
    super.initState();
    // The grid's days are *calendar* days the user reads, so they are held as
    // local dates (D9 §3.2). Stored instants stay UTC; only the grid's notion
    // of "which square" is local, and `eventsOnLocalDay` is what bridges them.
    final initial = widget.initialFocusedDay?.toLocal() ?? DateTime.now();
    _focusedDay = DateTime(initial.year, initial.month, initial.day);
    _selectedDay = _focusedDay;
    _index = widget.index;
  }

  @override
  void didUpdateWidget(WebworkCalendarView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A new index from the host replaces the locally re-projected one; the host
    // is the authority on which sections are in play.
    if (!identical(widget.index, oldWidget.index)) _index = widget.index;
  }

  String _mintId() => widget.newAppointmentId?.call() ?? const Uuid().v4();

  /// Opens [event]'s section: fires [WebworkCalendarView.onOpenSection] and
  /// shows the overlay editor (the section rendered in place over the
  /// calendar; closing returns to the calendar unchanged).
  void openEvent(WebworkCalendarEvent event) {
    final section = widget.resolver(WebworkRef(sectionId: event.sectionId));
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

  // ---------------------------------------------------------------- editing

  /// The section [event] can be written back to, or `null` when it cannot be.
  ///
  /// Collaboration-sourced events are excluded by source: their `sectionId`
  /// names the section they are *anchored on*, which is emphatically not
  /// where the appointment lives — D11 owns writing to the annotation store.
  WebworkSection? _editableSection(WebworkCalendarEvent event) {
    final section = _createTarget();
    if (section == null) return null;
    if (event.source != WebworkEventSource.section) return null;
    return section.id == event.sectionId ? section : null;
  }

  /// Applies [transform] to [section]'s appointment list as one edit.
  ///
  /// Every write in this view goes through here, so there is exactly one place
  /// that reports the inverse and re-projects the index — and no path that can
  /// do one without the other. The inverse and the `modified` stamp both come
  /// from the §2.3 mutation the codec performs; this view neither captures nor
  /// stamps, which is what keeps it on the one write path.
  void _mutate(
    WebworkSection section,
    String label,
    List<WebworkAppointment> Function(List<WebworkAppointment> current)
        transform,
  ) {
    final next = transform(_codec.appointmentsFromSection(section));
    final undo = _codec.storeAppointmentsInSection(section, next, label: label);
    // Null means the transform produced the list that was already stored — a
    // no-op edit, with nothing to undo and nothing for the host to save.
    if (undo == null) return;
    widget.onChanged?.call();
    setState(() => _index = _index.rebuild());
  }

  /// Creates an appointment on [day] (D9 §7's "tap an empty day").
  Future<void> createAppointment(DateTime day) async {
    final section = _createTarget();
    if (section == null) return;
    // The tapped square is a local day, and the default hour is a local hour:
    // "tap an empty day" means 09:00 where the user is, not 09:00Z (§3.2).
    final start = DateTime(day.year, day.month, day.day,
            WebworkAppointmentEditing.defaultStartHour)
        .toUtc();
    final draft = await showWebworkAppointmentEditor(
      context,
      initial: WebworkAppointment(
        id: _mintId(),
        // A blank title cannot be saved (the field is required), so a new
        // event opens with a placeholder rather than with a form that refuses
        // its own initial state.
        title: 'New event',
        start: start,
        end: start.add(const Duration(hours: 1)),
      ),
      heading: 'New appointment',
      submitLabel: 'Create',
    );
    if (draft == null || !mounted) return;
    _mutate(section, 'Add appointment', (current) => [...current, draft]);
  }

  /// The section every write in this view lands in, or `null` when there is
  /// none to write to.
  WebworkSection? _createTarget() =>
      widget.readOnly ? null : widget.section;

  Future<void> _runAction(
    _OccurrenceAction action,
    WebworkCalendarEvent event,
  ) async {
    final section = _editableSection(event);
    if (section == null) return;
    final id = event.appointment.id;
    final occurrenceStart = event.appointment.start;
    final series = _index.seriesOf(id);
    if (series == null) return;

    switch (action) {
      case _OccurrenceAction.deleteOccurrence:
        _mutate(
          section,
          'Delete occurrence',
          (current) => WebworkOccurrenceEdit.deleteOccurrence(
            current,
            appointmentId: id,
            occurrenceStart: occurrenceStart,
          ),
        );
      case _OccurrenceAction.deleteSeries:
        _mutate(
          section,
          'Delete appointment',
          (current) =>
              WebworkOccurrenceEdit.deleteSeries(current, appointmentId: id),
        );
      case _OccurrenceAction.editOccurrence:
        final edited = await showWebworkAppointmentEditor(
          context,
          initial: event.appointment,
          heading: 'This occurrence',
          // A detached occurrence does not recur (§4.4), so offering a repeat
          // control would offer to split a second series out of an exception.
          showRecurrence: false,
        );
        if (edited == null || !mounted) return;
        final newId = _mintId();
        _mutate(
          section,
          'Edit occurrence',
          (current) => WebworkOccurrenceEdit.detachOccurrence(
            current,
            appointmentId: id,
            occurrenceStart: occurrenceStart,
            edited: edited,
            newId: newId,
          ),
        );
      case _OccurrenceAction.editSeries:
        final edited = await showWebworkAppointmentEditor(
          context,
          initial: series,
          heading: series.recurrence == null ? 'Appointment' : 'All occurrences',
        );
        if (edited == null || !mounted) return;
        _mutate(
          section,
          'Edit appointment',
          (current) => WebworkOccurrenceEdit.replaceSeries(
            current,
            appointmentId: id,
            edited: edited,
          ),
        );
    }
  }

  // ------------------------------------------------------------------- view

  Widget _formatButton(CalendarFormat format, String label) {
    return TextButton(
      key: ValueKey('format-${format.name}'),
      onPressed: () => setState(() => _calendarFormat = format),
      child: Text(
        label,
        style: TextStyle(
          fontWeight:
              _calendarFormat == format ? FontWeight.bold : FontWeight.normal,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dayEvents = _selectedDay == null
        ? const <WebworkCalendarEvent>[]
        : _index.eventsOnLocalDay(_selectedDay!);
    final canCreate = _createTarget() != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (canCreate)
              IconButton(
                key: const ValueKey('calendar-add'),
                tooltip: 'New appointment',
                icon: const Icon(Icons.add),
                onPressed: () =>
                    createAppointment(_selectedDay ?? _focusedDay),
              ),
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
          eventLoader: _index.eventsOnLocalDay,
          onDaySelected: (selectedDay, focusedDay) => setState(() {
            _selectedDay = selectedDay;
            _focusedDay = focusedDay;
          }),
          onFormatChanged: (format) =>
              setState(() => _calendarFormat = format),
          onPageChanged: (focusedDay) => _focusedDay = focusedDay,
        ),
        // The selected day's event list — the "day view" of the navigation
        // trio; tapping an event opens its section (overlay pattern), and the
        // trailing menu carries the §4.4 occurrence actions.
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
                  trailing: _occurrenceMenu(event),
                  onTap: () => openEvent(event),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// The §4.4 action menu for one day-list row, or `null` when the row is not
  /// editable.
  Widget? _occurrenceMenu(WebworkCalendarEvent event) {
    if (_editableSection(event) == null) return null;
    final series = _index.seriesOf(event.appointment.id);
    if (series == null) return null;
    final repeats = series.recurrence != null;
    return PopupMenuButton<_OccurrenceAction>(
      key: ValueKey('occurrence-menu-${event.key.value}'),
      icon: const Icon(Icons.more_vert),
      onSelected: (action) => _runAction(action, event),
      itemBuilder: (context) => [
        if (repeats) ...[
          const PopupMenuItem(
            key: ValueKey('occurrence-edit-one'),
            value: _OccurrenceAction.editOccurrence,
            child: Text('Edit this occurrence'),
          ),
          const PopupMenuItem(
            key: ValueKey('occurrence-delete-one'),
            value: _OccurrenceAction.deleteOccurrence,
            child: Text('Delete this occurrence'),
          ),
          const PopupMenuDivider(),
        ],
        PopupMenuItem(
          key: const ValueKey('occurrence-edit-series'),
          value: _OccurrenceAction.editSeries,
          child: Text(repeats ? 'Edit all occurrences' : 'Edit'),
        ),
        PopupMenuItem(
          key: const ValueKey('occurrence-delete-series'),
          value: _OccurrenceAction.deleteSeries,
          child: Text(repeats ? 'Delete all occurrences' : 'Delete'),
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
