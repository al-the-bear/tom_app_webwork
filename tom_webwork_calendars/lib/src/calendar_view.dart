import 'dart:async';

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:flutter/material.dart';
import 'package:table_calendar/table_calendar.dart';
import 'package:tom_query/tom_query.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:uuid/uuid.dart';
import 'package:tom_calendar_ui/tom_calendar_ui.dart';

import 'calendar_theme.dart';
import 'event_key.dart';

/// The Webwork calendar: a [TableCalendar] over the aggregated event index
/// (§5.3 calendar sections + §6.1 sidecar-collaboration appointments), with
/// day/week/month navigation and the C4/o overlay-editor pattern — selecting
/// an event opens its section in an overlay rendered by Webwork's own
/// section renderer, returning to the calendar on close.
///
/// Events sourced from a **calendar section** are also editable in place
/// (D9 §7): tapping an empty day creates an appointment on it, tapping a
/// standalone event opens the appointment editor, tapping an occurrence of a
/// series opens the §4.4 four-action menu, and each day-list row carries the
/// same menu as a trailing button. Events sourced from the §6.1
/// **collaboration sidecar** are not editable here — they live in the
/// annotation store, not in a section body, and D11 owns writing there — so
/// tapping one opens the section it is anchored on, in an overlay.
///
/// A series whose rule is outside the §4.1 subset shows the custom-recurrence
/// badge (§4.3) in the day list and on the grid, so the reader sees why it
/// appears only once.
class WebworkCalendarView extends StatefulWidget {
  const WebworkCalendarView({
    super.key,
    required this.section,
    required this.scope,
    this.annotations,
    this.onBlockSelected,
    this.readOnly = false,
    this.onChanged,
    this.newAppointmentId,
    this.onOpenSection,
    this.clock = CalendarClock.system,
    this.onActionFocus,
  });

  /// The least height the view fills. A bounded height below it is treated as
  /// no bound: the view takes its natural height inside a scroll view, since
  /// the format row and a six-week month grid need about this much before the
  /// day list gets a line.
  static const double minimumFillHeight = 480;

  /// The calendar section this view shows and, unless [readOnly], writes to.
  ///
  /// The view's index is this section's own §5.3 body plus the folder's §6.1
  /// sidecar ([annotations]) — the D9 §5 *section* scope. The workspace scope
  /// is the shell's held index and is not this one.
  final WebworkSection section;

  /// The folder's D11 store, whose appointments (§6.1) join the section's own.
  /// Null where there is no folder store — a section rendered on its own.
  final WebworkAnnotationStore? annotations;

  /// Resolves the section an event belongs to (same resolver contract used
  /// by embeds everywhere else) — for *opening* an event, which every event
  /// supports.
  final WebworkRenderScope scope;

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
  /// Reports the tapped appointment as a D2 §4.1 block anchor, or clears it.
  ///
  /// The id is the **appointment's** id, which is what
  /// `webworkSectionPlainText` resolves against `content.appointments`.
  final ValueChanged<String?>? onBlockSelected;

  final void Function(WebworkSection section, TomIndexEntry<CalendarAppointment> event)?
  onOpenSection;

  /// What "today" is and whose days the grid, the day list and the editor
  /// read (D9 §3.2): the grid opens on [CalendarClock.today], and every
  /// instant is shown in [CalendarClock.frame]. The app passes its own clock,
  /// the device's; a test passes a fixed one.
  final CalendarClock clock;

  /// Hands the D12 §3.3 action table the `webwork.calendar.addAppointment`
  /// this view performs — on the day it has selected — or withdraws it with
  /// null. `WebworkContentViewContext.onActionFocus`.
  final ValueChanged<WebworkBodyFocus?>? onActionFocus;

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
  /// This view's index, **owned and followed** rather than rebuilt: it is
  /// built once per (section, store) and converges from the document's §8.2
  /// stream and the store's change stream, so an edit — from this view, an
  /// undo, a merge, a script — reaches the day list with no rebuild.
  late WebworkEventIndex _index;
  StreamSubscription<WebworkChangeEvent>? _documentFeed;
  StreamSubscription<WebworkAnnotationChange>? _storeFeed;

  /// Builds [_index] for the current widget and follows its two sources.
  ///
  /// Only events naming **this** section are folded in: `applyEvent` appends
  /// any section an event names, which is right for a document-wide index and
  /// would widen this one to every calendar section in the document.
  void _follow() {
    unawaited(_documentFeed?.cancel());
    unawaited(_storeFeed?.cancel());
    final section = widget.section;
    _index = WebworkEventIndex.build(
      sections: [section],
      annotations: widget.annotations,
    );
    final document = section.document;
    _documentFeed = document?.changes.listen((event) {
      if (event.sectionId != section.id) return;
      if (_index.applyEvent(event, document) && mounted) setState(() {});
    });
    _storeFeed = widget.annotations?.changes.listen((_) {
      if (_index.refreshAnnotations() && mounted) setState(() {});
    });
  }

  /// Test hooks: the current navigation state.
  @visibleForTesting
  CalendarFormat get calendarFormat => _calendarFormat;
  @visibleForTesting
  DateTime get focusedDay => _focusedDay;
  @visibleForTesting
  DateTime? get selectedDay => _selectedDay;

  /// Test hooks: the index this view follows, and whether it still follows
  /// anything — the observable halves of "converges instead of rebuilding"
  /// and "cancels on dispose".
  WebworkEventIndex get index => _index;
  @visibleForTesting
  bool get isFollowing => _documentFeed != null || _storeFeed != null;

  @override
  void initState() {
    super.initState();
    // The grid's days are *calendar* days the user reads, so they are held as
    // dates in the clock's frame (D9 §3.2). Stored instants stay UTC; only the
    // grid's notion of "which square" is the reader's, and `eventsOnDayIn` is
    // what bridges them.
    final today = widget.clock.today();
    _focusedDay = DateTime(today.year, today.month, today.day);
    _selectedDay = _focusedDay;
    _follow();
    _reportActionFocus();
  }

  /// The calendar is a section focus: the action it performs is a new
  /// appointment on the selected day, read when the action runs.
  void _reportActionFocus() {
    final report = widget.onActionFocus;
    if (report == null) return;
    report(_createTarget() == null
        ? null
        : WebworkBodyFocus(
            kind: WebworkFocusKind.section,
            perform: {
              webworkCalendarAddAppointmentId: () =>
                  _createAppointment(_selectedDay ?? _focusedDay),
            },
          ));
  }

  @override
  void didUpdateWidget(WebworkCalendarView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Only a different section object or store needs a new index. A parent
    // rebuild hands down the same two, and discarding the followed index then
    // would throw its convergence away once per rebuild. A merge replaces the
    // document model, so the section object changes and the new document is
    // followed instead.
    if (!identical(widget.section, oldWidget.section) ||
        !identical(widget.annotations, oldWidget.annotations)) {
      _follow();
    }
    // Re-reported only when read-only changes: the callback is a new closure
    // on every parent build, and the action reads the selected day when it
    // runs rather than when it was reported.
    if (widget.readOnly != oldWidget.readOnly) _reportActionFocus();
  }

  /// The events of one square of the grid.
  ///
  /// The grid names a square by a **date** — year, month, day — and hands it
  /// over as a UTC midnight. That is not a moment: read as one, west of UTC it
  /// is the evening before, and every square would show its neighbour's
  /// events. So the fields are taken as the date they are.
  List<TomIndexEntry<CalendarAppointment>> _eventsOnSquare(DateTime day) =>
      _index.eventsOnDayIn(day, widget.clock.frame);

  String _mintId() => widget.newAppointmentId?.call() ?? const Uuid().v4();

  /// The id last reported, so re-opening the same event does not re-report it.
  String? _reported;

  /// Reports the tapped event's appointment as this section's block anchor —
  /// **when it is one**.
  ///
  /// The view is an aggregation, not a projection of one body: the index also
  /// carries the folder's D9 §6.1 sidecar appointments, which are anchored on
  /// other sections and are not in any `content.appointments` at all. A
  /// reporter that forwarded whatever was tapped would therefore hand the
  /// shell an id belonging to a different section, and the annotation written
  /// against it would quote nothing. Both halves are checked: the event must
  /// come from *this* section, and the id must resolve in its body.
  void _report(TomIndexEntry<CalendarAppointment> event) {
    final section = widget.section;
    final id = event.payload.id;
    final anchored =
        event.ownerId == section.id &&
        webworkSectionHasBlock(section, id);
    final next = anchored ? id : null;
    if (next == _reported) return;
    _reported = next;
    widget.onBlockSelected?.call(next);
  }

  @override
  void dispose() {
    unawaited(_documentFeed?.cancel());
    unawaited(_storeFeed?.cancel());
    _documentFeed = null;
    _storeFeed = null;
    widget.onBlockSelected?.call(null);
    widget.onActionFocus?.call(null);
    super.dispose();
  }

  /// Opens [event]'s section: fires [WebworkCalendarView.onOpenSection] and
  /// shows the overlay editor (the section rendered in place over the
  /// calendar; closing returns to the calendar unchanged).
  void _openEvent(TomIndexEntry<CalendarAppointment> event) {
    _report(event);
    final section = widget.scope.resolver(WebworkRef.section(event.ownerId));
    if (section == null) return;
    widget.onOpenSection?.call(section, event);
    unawaited(showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        key: ValueKey('overlay-${event.payload.id}'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // **A finite height, stated here.** A dialog shrink-wraps, so
              // its child is laid out with an unbounded height — and what
              // goes in here is an arbitrary section drawn through the one
              // registry, including bodies that fill the space they are
              // given. A calendar is one of them, and an event on a calendar
              // section opens that same section, so the overlay routinely
              // contains a body with an `Expanded` in it. Unbounded, that
              // asserts during layout instead of rendering.
              //
              // The ceiling is named here, and the body decides what to do
              // under it — a filling body sizes itself when nothing bounds it
              // (see `_dayList`), so the scroll view below is safe rather
              // than the cause of the same problem one widget further in.
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * 0.7,
                ),
                child: SingleChildScrollView(
                  child: WebworkSectionView(
                    section: section,
                    depth: 1,
                    scope: widget.scope,
                  ),
                ),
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
    ));
  }

  // ---------------------------------------------------------------- editing

  /// The section [event] can be written back to, or `null` when it cannot be.
  ///
  /// Collaboration-sourced events are excluded by source: their `sectionId`
  /// names the section they are *anchored on*, which is emphatically not
  /// where the appointment lives — D11 owns writing to the annotation store.
  WebworkSection? _editableSection(TomIndexEntry<CalendarAppointment> event) {
    final section = _createTarget();
    if (section == null) return null;
    if (event.origin != WebworkIndexSource.section) return null;
    return section.id == event.ownerId ? section : null;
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
    List<CalendarAppointment> Function(List<CalendarAppointment> current)
    transform,
  ) {
    final next = transform(_codec.appointmentsFromSection(section));
    final undo = _codec.storeAppointmentsInSection(section, next, label: label);
    // Null means the transform produced the list that was already stored — a
    // no-op edit, with nothing to undo and nothing for the host to save.
    if (undo == null) return;
    // No re-projection here: the write went through the §2.3 API, which
    // emitted, and [_follow]'s subscription has already folded it in.
    widget.onChanged?.call();
  }

  /// Creates an appointment on [day] (D9 §7's "tap an empty day").
  Future<void> _createAppointment(DateTime day) async {
    final section = _createTarget();
    if (section == null) return;
    // The tapped square is the reader's day, and the default hour is theirs:
    // "tap an empty day" means 09:00 where the user is, not 09:00Z (§3.2).
    final frame = widget.clock.frame;
    final start = frame.instant(
      day.year,
      day.month,
      day.day,
      CalendarAppointmentEditing.defaultStartHour,
    );
    final draft = await showTomAppointmentEditor(
      context,
      initial: CalendarAppointment(
        id: _mintId(),
        // A blank title cannot be saved (the field is required), so a new
        // event opens with a placeholder rather than with a form that refuses
        // its own initial state.
        title: 'New event',
        start: start,
        end: start.add(const Duration(hours: 1)),
        // Where it is being created is here, and now is when that is known.
        createdIn: CalendarAppointment.encodeOffset(frame.offsetAt(start)),
      ),
      frame: frame,
      heading: 'New appointment',
      submitLabel: 'Create',
    );
    if (draft == null || !mounted) return;
    _mutate(section, 'Add appointment', (current) => [...current, draft]);
  }

  /// The section every write in this view lands in, or `null` when there is
  /// none to write to.
  WebworkSection? _createTarget() => widget.readOnly ? null : widget.section;

  Future<void> _runAction(
    _OccurrenceAction action,
    TomIndexEntry<CalendarAppointment> event,
  ) async {
    final section = _editableSection(event);
    if (section == null) return;
    final id = event.payload.id;
    final occurrenceStart = event.payload.start;
    final series = _index.seriesOf(id);
    if (series == null) return;

    switch (action) {
      case _OccurrenceAction.deleteOccurrence:
        _mutate(
          section,
          'Delete occurrence',
          (current) => CalendarOccurrenceEdit.deleteOccurrence(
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
              CalendarOccurrenceEdit.deleteSeries(current, appointmentId: id),
        );
      case _OccurrenceAction.editOccurrence:
        final edited = await showTomAppointmentEditor(
          context,
          initial: event.payload,
          frame: widget.clock.frame,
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
          (current) => CalendarOccurrenceEdit.detachOccurrence(
            current,
            appointmentId: id,
            occurrenceStart: occurrenceStart,
            edited: edited,
            newId: newId,
          ),
        );
      case _OccurrenceAction.editSeries:
        final edited = await showTomAppointmentEditor(
          context,
          initial: series,
          frame: widget.clock.frame,
          heading: series.recurrence == null
              ? 'Appointment'
              : 'All occurrences',
        );
        if (edited == null || !mounted) return;
        _mutate(
          section,
          'Edit appointment',
          (current) => CalendarOccurrenceEdit.replaceSeries(
            current,
            appointmentId: id,
            edited: edited,
            frame: widget.clock.frame,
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
          fontWeight: _calendarFormat == format
              ? FontWeight.bold
              : FontWeight.normal,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dayEvents = _selectedDay == null
        ? const <TomIndexEntry<CalendarAppointment>>[]
        : _eventsOnSquare(_selectedDay!);
    final canCreate = _createTarget() != null;
    // **A body that fills has to say what it does when nothing bounds it.**
    // The §3.7 section frame lays its body out inside a `Column`, which hands
    // every non-flex child an unbounded height — so an embedded calendar, and
    // a calendar opened in this view's own overlay (an event on a calendar
    // section resolves to that same section), reach `build` with
    // `maxHeight == infinity`. An `Expanded` there is not a layout that looks
    // wrong, it is an assertion during layout: the section renders as a red
    // box wherever it is embedded.
    //
    // Constraining it from outside cannot work, because the frame's own
    // `Column` re-unbounds whatever an ancestor decided. So the decision is
    // made here, where the content is: fill when there is something to fill,
    // and fall back to a fixed slice of the day list when there is not.
    //
    // A bottom closer than the calendar itself needs is not one it can fill:
    // the format row and the month grid alone are taller, and the column
    // overflowed — a D5 §5 merge pane, which divides the dialog between three
    // sides and a result, bounds a body to well under that. Below
    // [WebworkCalendarView.minimumFillHeight] the view takes its natural
    // height and scrolls, as it does where nothing bounds it.
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        final bounded = height.isFinite &&
            height >= WebworkCalendarView.minimumFillHeight;
        final column = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // A wrap and not a row: a calendar in a narrow place — a merge
            // pane beside two others (D5 §5) — has less width than the four
            // controls, and they go to a second line rather than off the edge.
            Wrap(
              alignment: WrapAlignment.end,
              children: [
                if (canCreate)
                  IconButton(
                    key: const ValueKey('calendar-add'),
                    // The D12 §3.3 entry's label and icon: the same command
                    // both hosts offer, drawn where the calendar puts it.
                    tooltip: webworkAction(webworkCalendarAddAppointmentId)
                        .label,
                    icon: Icon(
                        webworkAction(webworkCalendarAddAppointmentId).icon),
                    onPressed: () =>
                        _createAppointment(_selectedDay ?? _focusedDay),
                  ),
                _formatButton(CalendarFormat.month, 'Month'),
                _formatButton(CalendarFormat.twoWeeks, '2 Weeks'),
                _formatButton(CalendarFormat.week, 'Week'),
              ],
            ),
            TableCalendar<TomIndexEntry<CalendarAppointment>>(
              firstDay: _firstDay,
              lastDay: _lastDay,
              focusedDay: _focusedDay,
              calendarFormat: _calendarFormat,
              // Every colour from the scheme (wonetestb4).
              headerStyle: webworkCalendarHeaderStyle(Theme.of(context)),
              calendarStyle: webworkCalendarStyle(Theme.of(context)),
              daysOfWeekStyle: webworkDaysOfWeekStyle(Theme.of(context)),
              selectedDayPredicate: (day) => isSameDay(_selectedDay, day),
              eventLoader: _eventsOnSquare,
              onDaySelected: _onDaySelected,
              calendarBuilders: CalendarBuilders(
                singleMarkerBuilder: _marker,
              ),
              onFormatChanged: (format) =>
                  setState(() => _calendarFormat = format),
              onPageChanged: (focusedDay) => _focusedDay = focusedDay,
            ),
            // The selected day's event list — the "day view" of the navigation
            // trio; tapping an event opens its section (overlay pattern), and the
            // trailing menu carries the §4.4 occurrence actions.
            _dayList(
              bounded: bounded,
              child: ListView(
                // Shrink-wrapped when unbounded so the list takes only what
                // it needs; still scrollable, because `_dayList` caps it and
                // a capped list that cannot scroll overflows instead.
                shrinkWrap: !bounded,
                children: [
                  for (final event in dayEvents)
                    Builder(
                      builder: (tileContext) => ListTile(
                        key: event.key,
                        dense: true,
                        leading: Icon(
                          event.origin == WebworkIndexSource.collaboration
                              ? Icons.people_outline
                              : Icons.event,
                        ),
                        title: _hasCustomRule(event)
                            ? Row(
                                children: [
                                  Flexible(child: Text(event.payload.title)),
                                  const SizedBox(width: 6),
                                  _customBadge(event),
                                ],
                              )
                            : Text(event.payload.title),
                        subtitle: Text(_when(event.payload)),
                        trailing: _occurrenceMenu(event),
                        onTap: () => _activateEvent(event, tileContext),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
        return bounded || !height.isFinite
            ? column
            : SingleChildScrollView(child: column);
      },
    );
  }

  /// Wraps the day list so it fills the remaining height when there is one,
  /// and takes only what it needs when there is not.
  ///
  /// The unbounded arm caps the height rather than letting the list grow
  /// without limit: an embedded calendar is one element of a host's flow, and
  /// a day with forty appointments must not push the rest of the host off the
  /// page. Above the cap the list scrolls on its own.
  Widget _dayList({required bool bounded, required Widget child}) => bounded
      ? Expanded(child: child)
      : ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 240),
          child: child,
        );

  /// The §4.4 action menu for one day-list row, or `null` when the row is not
  /// editable.
  Widget? _occurrenceMenu(TomIndexEntry<CalendarAppointment> event) {
    if (_editableSection(event) == null) return null;
    final series = _index.seriesOf(event.payload.id);
    if (series == null) return null;
    final repeats = series.recurrence != null;
    return PopupMenuButton<_OccurrenceAction>(
      key: ValueKey('occurrence-menu-${event.key.value}'),
      icon: const Icon(Icons.more_vert),
      onSelected: (action) => _runAction(action, event),
      itemBuilder: (context) => _occurrenceItems(repeats),
    );
  }

  /// The §4.4 actions: four for an occurrence of a series, two (edit,
  /// delete) for a standalone appointment.
  static List<PopupMenuEntry<_OccurrenceAction>> _occurrenceItems(
          bool repeats) =>
      [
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
      ];

  /// What tapping a day-list row does (D9 §7).
  ///
  /// An event this view can write: a standalone appointment opens the
  /// appointment editor, and an occurrence of a series opens the four-action
  /// menu at the row — "edit" alone would have to guess whether the user
  /// meant the occurrence or the series, and §4.4 makes that the user's call.
  /// Any other event — a sidecar appointment, or every event of a read-only
  /// view — opens the section it belongs to, in an overlay (§5).
  Future<void> _activateEvent(
    TomIndexEntry<CalendarAppointment> event, [
    BuildContext? anchor,
  ]) async {
    final series = _index.seriesOf(event.payload.id);
    if (_editableSection(event) == null || series == null) {
      _openEvent(event);
      return;
    }
    _report(event);
    if (series.recurrence == null) {
      await _runAction(_OccurrenceAction.editSeries, event);
      return;
    }
    final action = await showMenu<_OccurrenceAction>(
      context: context,
      position: _menuPosition(anchor ?? context),
      items: _occurrenceItems(true),
    );
    if (action == null || !mounted) return;
    await _runAction(action, event);
  }

  /// The rectangle of [anchor] in the overlay, for a menu opened at it.
  RelativeRect _menuPosition(BuildContext anchor) {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final box = anchor.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) {
      return RelativeRect.fromSize(Rect.zero, overlay.size);
    }
    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
    final bottomRight = box.localToGlobal(
      box.size.bottomRight(Offset.zero),
      ancestor: overlay,
    );
    return RelativeRect.fromRect(
      Rect.fromPoints(topLeft, bottomRight),
      Offset.zero & overlay.size,
    );
  }

  /// A tap on a grid square selects it; on an **empty** square of a view
  /// that can write, it also creates an appointment there (D9 §7).
  void _onDaySelected(DateTime selectedDay, DateTime focusedDay) {
    setState(() {
      _selectedDay = selectedDay;
      _focusedDay = focusedDay;
    });
    if (_createTarget() != null && _eventsOnSquare(selectedDay).isEmpty) {
      unawaited(_createAppointment(selectedDay));
    }
  }

  /// Whether [event]'s series carries a rule outside the §4.1 subset (§4.3).
  bool _hasCustomRule(TomIndexEntry<CalendarAppointment> event) {
    final series = _index.seriesOf(event.payload.id);
    return series != null &&
        series.recurrence != null &&
        series.recurrenceRule == null;
  }

  /// The day-list form of the §4.3 custom-recurrence badge — the same badge
  /// the editor shows, so the reader learns one sign.
  Widget _customBadge(TomIndexEntry<CalendarAppointment> event) => Tooltip(
        message: 'Custom recurrence: shown once, kept as written',
        child: Chip(
          key: ValueKey('custom-recurrence-${event.key.value}'),
          avatar: const Icon(Icons.repeat, size: 14),
          label: const Text('Custom recurrence'),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          labelStyle: Theme.of(context).textTheme.labelSmall,
        ),
      );

  /// A grid marker: the default dot, or — for a series with a custom rule —
  /// the repeat sign of the §4.3 badge.
  Widget? _marker(
    BuildContext context,
    DateTime day,
    TomIndexEntry<CalendarAppointment> event,
  ) {
    if (!_hasCustomRule(event)) return null;
    return Icon(
      Icons.repeat,
      key: ValueKey('grid-custom-recurrence-${event.key.value}'),
      size: 10,
      color: Theme.of(context).colorScheme.primary,
      semanticLabel: 'Custom recurrence',
    );
  }

  /// The day-list "when" line (D9 §3.5): UTC, the reader's clock, and the
  /// clock of the place the appointment was created in when that is a third
  /// thing. An all-day appointment is a date and reads as one.
  String _when(CalendarAppointment a) =>
      calendarDescribeTimes(a, local: widget.clock.frame);
}
