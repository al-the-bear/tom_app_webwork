/// The two instant-editing fields the calendar surfaces share.
///
/// Both edit **one half** of a `DateTime` and leave the other alone, which is
/// what lets the D9 §7 overlay show a date and a time side by side over a
/// single stored instant instead of keeping two half-values in step by hand.
///
/// In both, the text field *is* the value and the picker writes into it. The
/// canonical form (D9 §2.2 `yyyy-MM-dd` and `HH:mm:ss`) is what the document
/// stores, so typing it is exact and lossless; a picker as the source of truth
/// would make the field a mirror that has to be reconciled.
library;

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// Edits the **date** of [value], preserving its time of day.
class WebworkDateField extends StatefulWidget {
  const WebworkDateField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.validator,
  });

  final String label;

  /// The instant being edited; only its `yyyy-MM-dd` is shown.
  final DateTime value;

  /// Receives [value] moved to the typed/picked date, same wall clock.
  final ValueChanged<DateTime> onChanged;

  /// Additional validation on the composed instant, run after the format check.
  final String? Function(DateTime?)? validator;

  @override
  State<WebworkDateField> createState() => _WebworkDateFieldState();
}

class _WebworkDateFieldState extends State<WebworkDateField> {
  static final RegExp _pattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: _text);
  }

  String get _text => WebworkAppointment.encodeDate(widget.value);

  @override
  void didUpdateWidget(WebworkDateField oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Overwrite only when the text parses to a *different* date than the one
    // now held. Half-typed text is left alone — the validator speaks to that —
    // because rewriting it mid-keystroke would fight the cursor.
    final typed = _parse(_controller.text);
    if (typed != null && typed != widget.value.toUtc()) {
      _controller.text = _text;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// The typed date carrying [WebworkDateField.value]'s wall clock, or `null`
  /// when the text is not a canonical date.
  DateTime? _parse(String text) {
    if (!_pattern.hasMatch(text)) return null;
    final date = DateTime.tryParse('${text}T00:00:00Z');
    if (date == null) return null;
    final v = widget.value.toUtc();
    return DateTime.utc(
        date.year, date.month, date.day, v.hour, v.minute, v.second);
  }

  Future<void> _pick() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: widget.value,
      firstDate: DateTime.utc(2000),
      lastDate: DateTime.utc(2100),
    );
    if (picked == null) return;
    final v = widget.value.toUtc();
    final composed = DateTime.utc(
        picked.year, picked.month, picked.day, v.hour, v.minute, v.second);
    _controller.text = WebworkAppointment.encodeDate(composed);
    widget.onChanged(composed);
  }

  @override
  Widget build(BuildContext context) => TextFormField(
        controller: _controller,
        decoration: InputDecoration(
          labelText: widget.label,
          suffixIcon: IconButton(
            icon: const Icon(Icons.calendar_today),
            onPressed: _pick,
          ),
        ),
        validator: (_) {
          final parsed = _parse(_controller.text);
          if (parsed == null) return 'Use yyyy-MM-dd';
          return widget.validator?.call(parsed);
        },
        onChanged: (text) {
          final parsed = _parse(text);
          if (parsed != null) widget.onChanged(parsed);
        },
      );
}

/// Edits the **time of day** of [value], preserving its date.
///
/// Seconds are shown because D9 §2.2 stores them: hiding a field the format
/// keeps would silently zero an imported event's odd start time on the first
/// unrelated edit.
class WebworkTimeField extends StatefulWidget {
  const WebworkTimeField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.validator,
  });

  final String label;
  final DateTime value;
  final ValueChanged<DateTime> onChanged;
  final String? Function(DateTime?)? validator;

  @override
  State<WebworkTimeField> createState() => _WebworkTimeFieldState();
}

class _WebworkTimeFieldState extends State<WebworkTimeField> {
  static final RegExp _pattern = RegExp(r'^(\d{2}):(\d{2}):(\d{2})$');

  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: _text);
  }

  String get _text {
    final v = widget.value.toUtc();
    String p2(int n) => n.toString().padLeft(2, '0');
    return '${p2(v.hour)}:${p2(v.minute)}:${p2(v.second)}';
  }

  @override
  void didUpdateWidget(WebworkTimeField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_parse(_controller.text) != widget.value.toUtc()) {
      _controller.text = _text;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  DateTime? _parse(String text) {
    final match = _pattern.firstMatch(text);
    if (match == null) return null;
    final h = int.parse(match.group(1)!);
    final m = int.parse(match.group(2)!);
    final s = int.parse(match.group(3)!);
    if (h > 23 || m > 59 || s > 59) return null;
    final v = widget.value.toUtc();
    return DateTime.utc(v.year, v.month, v.day, h, m, s);
  }

  Future<void> _pick() async {
    final v = widget.value.toUtc();
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: v.hour, minute: v.minute),
    );
    if (picked == null) return;
    // The picker has no seconds, so picking a time zeroes them — an explicit
    // consequence of using it, not a silent truncation of what was typed.
    final composed =
        DateTime.utc(v.year, v.month, v.day, picked.hour, picked.minute);
    String p2(int n) => n.toString().padLeft(2, '0');
    _controller.text = '${p2(picked.hour)}:${p2(picked.minute)}:00';
    widget.onChanged(composed);
  }

  @override
  Widget build(BuildContext context) => TextFormField(
        controller: _controller,
        decoration: InputDecoration(
          labelText: widget.label,
          suffixIcon: IconButton(
            icon: const Icon(Icons.schedule),
            onPressed: _pick,
          ),
        ),
        validator: (_) {
          final parsed = _parse(_controller.text);
          if (parsed == null) return 'Use HH:mm:ss';
          return widget.validator?.call(parsed);
        },
        onChanged: (text) {
          final parsed = _parse(text);
          if (parsed != null) widget.onChanged(parsed);
        },
      );
}
