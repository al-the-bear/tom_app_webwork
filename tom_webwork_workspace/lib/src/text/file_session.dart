/// D36 §6: the editing contract every file editor keeps, implemented once.
///
/// A [WebworkFileSession] is one open file: its decoded text, the encoding a
/// save writes back, the revision it was read at, its own undo history, and
/// what happened to it on disk since. Every editor — the todo-file editor
/// here, and those that follow — edits through it, so byte preservation,
/// explicit save, the external-change bar and undo per file are one
/// implementation rather than one per kind of file.
library;

import 'package:flutter/foundation.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart' show WebworkFileKind, webworkFileKindOf;

import '../file_tree.dart';
import 'text_codec.dart';

/// D36 §6.5: larger than this opens read-only.
const int webworkReadOnlyAbove = 2 * 1024 * 1024;

/// D36 §6.5: larger than this is not opened.
const int webworkRefuseAbove = 50 * 1024 * 1024;

/// How long a pause ends one burst of typing and starts the next entry.
const Duration webworkFileTypingPause = Duration(milliseconds: 1500);

/// D36 §6.4: a file's history keeps this many entries, oldest dropped first.
const int webworkFileHistoryDepth = 1000;

/// Where a session is.
enum WebworkFileSessionState {
  loading,
  ready,

  /// The file is not there — removed before it was opened.
  missing,

  /// Larger than [webworkRefuseAbove], binary, or unreadable: [refusal] says.
  refused,
}

/// One entry of a file's history.
sealed class WebworkFileHistoryEntry {
  const WebworkFileHistoryEntry(this.label);

  /// What the entry did, as the history and the undo tooltip show it.
  final String label;
}

/// A text edit (D36 §6.4): [removed] at [start] was replaced by [inserted].
/// One structured edit is one of these however many lines it touched.
class WebworkFileTextEdit extends WebworkFileHistoryEntry {
  const WebworkFileTextEdit(
      super.label, this.start, this.removed, this.inserted);

  final int start;
  final String removed;
  final String inserted;
}

/// An act that wrote to disk when it was made — an archive, a delete — whose
/// undo and redo write to disk too (D36 §7.4). Each answers the file's text
/// and revision as the act left it.
class WebworkFileDiskAct extends WebworkFileHistoryEntry {
  const WebworkFileDiskAct(super.label,
      {required this.undo, required this.redo});

  final Future<WebworkFileContent> Function() undo;
  final Future<WebworkFileContent> Function() redo;
}

/// The file changed on disk while the tab held unsaved edits (D36 §6.3).
class WebworkFileExternalChange {
  const WebworkFileExternalChange.modified(this.theirs, this.revision)
      : deleted = false;
  const WebworkFileExternalChange.deleted()
      : theirs = null,
        revision = null,
        deleted = true;

  final bool deleted;

  /// The file's text now, when it was modified.
  final String? theirs;
  final WebworkFileRevision? revision;
}

/// How a save ended.
enum WebworkFileSaveOutcome {
  saved,

  /// Nothing to save.
  clean,

  /// The file changed on disk: [WebworkFileSession.external] says how, and
  /// the user chooses before anything is written.
  conflict,

  /// The session is read-only, or its editor refused.
  refused,
}

/// One open file.
class WebworkFileSession extends ChangeNotifier {
  WebworkFileSession({required this.tree, required this.path});

  final WebworkFileTree tree;

  /// The path relative to [tree]'s root.
  final String path;

  WebworkFileSessionState _state = WebworkFileSessionState.loading;
  WebworkFileSessionState get state => _state;

  String? _refusal;

  /// Why the file was not opened, when [state] is `refused`.
  String? get refusal => _refusal;

  String _text = '';
  String _saved = '';
  WebworkTextEncoding _encoding = WebworkTextEncoding.utf8;
  WebworkFileRevision? _revision;
  String? _readOnly;
  WebworkFileExternalChange? _external;
  bool _deletedOnDisk = false;
  String? _notice;

  final List<WebworkFileHistoryEntry> _undo = [];
  final List<WebworkFileHistoryEntry> _redo = [];

  /// The text as edited.
  String get text => _text;

  WebworkTextEncoding get encoding => _encoding;

  /// The revision the session last read or wrote.
  WebworkFileRevision? get revision => _revision;

  /// Why the file cannot be edited, or null when it can (D36 §6.5).
  String? get readOnlyReason => _readOnly;

  /// Unsaved edits.
  bool get dirty => _state == WebworkFileSessionState.ready && _text != _saved;

  /// The external change waiting for the user's choice, or null.
  WebworkFileExternalChange? get external => _external;

  /// The file was deleted on disk; Save recreates it.
  bool get deletedOnDisk => _deletedOnDisk;

  /// A one-off message for the tab ("Reloaded: changed on disk"); the reader
  /// takes it.
  String? takeNotice() {
    final n = _notice;
    _notice = null;
    return n;
  }

  /// Consulted before a save writes. A todo file refuses while invalid
  /// unless the user insists (D36 §7.3); the editor sets this.
  Future<bool> Function()? beforeSave;

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  /// The history, oldest first — for tests and the history view.
  List<WebworkFileHistoryEntry> get history => List.unmodifiable(_undo);

  /// Reads the file. Opening never writes (D36 §6.1).
  ///
  /// A new session is already loading, and is created while a tab builds, so
  /// nothing is announced until the read has answered.
  Future<void> load() async {
    try {
      final entry = await tree.stat(path);
      if (entry == null) {
        _state = WebworkFileSessionState.missing;
        notifyListeners();
        return;
      }
      if (entry.size > webworkRefuseAbove) {
        _refuse('This file is ${(entry.size / (1024 * 1024)).toStringAsFixed(1)}'
            ' MiB; files larger than 50 MiB are not opened.');
        return;
      }
      final content = await tree.read(path);
      // Only a file no kind claims is judged by its bytes (D36 §5.1).
      final name = path.split('/').last;
      if (webworkFileKindOf(name, head: content.bytes) ==
          WebworkFileKind.binary) {
        _refuse('This is not a text file, and Webwork has no editor for it.');
        return;
      }
      _adopt(content);
      _state = WebworkFileSessionState.ready;
    } on Object catch (e) {
      _refuse('This file could not be read: $e');
      return;
    }
    notifyListeners();
  }

  void _refuse(String reason) {
    _refusal = reason;
    _state = WebworkFileSessionState.refused;
    notifyListeners();
  }

  void _adopt(WebworkFileContent content) {
    _lastGroup = null;
    final decoded = webworkDecodeTextBytes(content.bytes);
    _text = decoded.text;
    _saved = decoded.text;
    _encoding = decoded.encoding;
    _revision = content.revision;
    _deletedOnDisk = false;
    _readOnly = content.bytes.length > webworkReadOnlyAbove
        ? 'This file is larger than 2 MiB and is shown read-only.'
        : !decoded.encoding.writable
            ? 'This file is not UTF-8 or UTF-16 and is shown read-only, as '
                'Latin-1.'
            : null;
  }

  /// Replaces the text with [newText] as one history entry labelled [label].
  ///
  /// Typing is many edits and one gesture: edits that name the same [group]
  /// and follow each other within [webworkFileTypingPause] merge into one
  /// entry, so one Undo takes back a burst of typing rather than a letter.
  void edit(String newText, String label, {String? group}) {
    if (_readOnly != null) throw StateError(_readOnly!);
    if (newText == _text) return;
    final now = DateTime.now();
    final last = _undo.isEmpty ? null : _undo.last;
    if (group != null &&
        group == _lastGroup &&
        last is WebworkFileTextEdit &&
        _redo.isEmpty &&
        _lastEditAt != null &&
        now.difference(_lastEditAt!) <= webworkFileTypingPause) {
      // The text before the last entry, and one replacement from it.
      final before = _text.replaceRange(
          last.start, last.start + last.inserted.length, last.removed);
      _undo.removeLast();
      final change = _diff(before, newText);
      if (change.$2.isNotEmpty || change.$3.isNotEmpty) {
        _push(WebworkFileTextEdit(last.label, change.$1, change.$2, change.$3));
      }
    } else {
      final change = _diff(_text, newText);
      _push(WebworkFileTextEdit(label, change.$1, change.$2, change.$3));
    }
    _redo.clear();
    _lastGroup = group;
    _lastEditAt = now;
    _text = newText;
    notifyListeners();
  }

  String? _lastGroup;
  DateTime? _lastEditAt;

  void _push(WebworkFileHistoryEntry entry) {
    _undo.add(entry);
    if (_undo.length > webworkFileHistoryDepth) _undo.removeAt(0);
  }

  /// The smallest single replacement turning [a] into [b].
  static (int, String, String) _diff(String a, String b) {
    var start = 0;
    final limit = a.length < b.length ? a.length : b.length;
    while (start < limit && a.codeUnitAt(start) == b.codeUnitAt(start)) {
      start++;
    }
    var endA = a.length;
    var endB = b.length;
    while (endA > start &&
        endB > start &&
        a.codeUnitAt(endA - 1) == b.codeUnitAt(endB - 1)) {
      endA--;
      endB--;
    }
    return (start, a.substring(start, endA), b.substring(start, endB));
  }

  /// Undoes the newest entry. An act that wrote to disk is undone on disk,
  /// and only while the tab has no other unsaved edits — otherwise the write
  /// would carry them too.
  Future<void> undo() => _step(_undo, _redo, reverse: true);

  Future<void> redo() => _step(_redo, _undo, reverse: false);

  Future<void> _step(
    List<WebworkFileHistoryEntry> from,
    List<WebworkFileHistoryEntry> to, {
    required bool reverse,
  }) async {
    if (from.isEmpty) return;
    final entry = from.last;
    switch (entry) {
      case WebworkFileTextEdit():
        final (find, put) = reverse
            ? (entry.inserted, entry.removed)
            : (entry.removed, entry.inserted);
        _text = _text.replaceRange(entry.start, entry.start + find.length, put);
      case WebworkFileDiskAct():
        if (_text != _saved) {
          throw StateError('Save or discard the unsaved edits before '
              '${reverse ? 'undoing' : 'redoing'} "${entry.label}".');
        }
        final result = await (reverse ? entry.undo() : entry.redo());
        final decoded = webworkDecodeTextBytes(result.bytes);
        _text = decoded.text;
        _saved = decoded.text;
        _revision = result.revision;
    }
    from.removeLast();
    to.add(entry);
    _lastGroup = null;
    notifyListeners();
  }

  /// Records an act that has already written to disk, leaving the file at
  /// [result]. It joins the history like an edit (D36 §7.4).
  void recordDiskAct(WebworkFileDiskAct act, WebworkFileContent result) {
    final decoded = webworkDecodeTextBytes(result.bytes);
    _text = decoded.text;
    _saved = decoded.text;
    _revision = result.revision;
    _push(act);
    _redo.clear();
    notifyListeners();
  }

  /// Writes the text (D36 §6.2). Checks the disk first and never writes over
  /// a file that changed since it was read (§6.3).
  Future<WebworkFileSaveOutcome> save() async {
    if (_readOnly != null || _state != WebworkFileSessionState.ready) {
      return WebworkFileSaveOutcome.refused;
    }
    if (!dirty && !_deletedOnDisk) return WebworkFileSaveOutcome.clean;
    if (_external != null) return WebworkFileSaveOutcome.conflict;
    if (!_deletedOnDisk) {
      await checkExternal();
      if (_external != null) return WebworkFileSaveOutcome.conflict;
    }
    final guard = beforeSave;
    if (guard != null && !await guard()) return WebworkFileSaveOutcome.refused;
    try {
      _revision = await tree.write(
        path,
        webworkEncodeText(_text, _encoding),
        expected: _deletedOnDisk ? null : _revision,
      );
    } on WebworkFileConflict {
      await checkExternal();
      return WebworkFileSaveOutcome.conflict;
    }
    _saved = _text;
    _deletedOnDisk = false;
    notifyListeners();
    return WebworkFileSaveOutcome.saved;
  }

  /// Compares the disk with what the session read (D36 §6.3): on a watch
  /// event, on focus, before a save.
  Future<void> checkExternal() async {
    if (_state != WebworkFileSessionState.ready) return;
    final entry = await tree.stat(path);
    if (entry == null) {
      if (!_deletedOnDisk) {
        _deletedOnDisk = true;
        _external = null;
        notifyListeners();
      }
      return;
    }
    final WebworkFileContent content;
    try {
      content = await tree.read(path);
    } on Object {
      return;
    }
    if (!_deletedOnDisk && content.revision == _revision) return;
    if (_text == _saved && !_deletedOnDisk) {
      // Clean: reload, and the history goes with the text it described.
      _adopt(content);
      _undo.clear();
      _redo.clear();
      _external = null;
      _notice = 'Reloaded: changed on disk';
      notifyListeners();
      return;
    }
    final theirs = webworkDecodeTextBytes(content.bytes).text;
    _deletedOnDisk = false;
    _external = WebworkFileExternalChange.modified(theirs, content.revision);
    notifyListeners();
  }

  /// Keep mine: the next save overwrites the changed file.
  void keepMine() {
    final change = _external;
    if (change == null) return;
    _revision = change.revision;
    _external = null;
    notifyListeners();
  }

  /// Take theirs: reload, dropping the unsaved edits and the history.
  void takeTheirs() {
    final change = _external;
    if (change == null) return;
    _lastGroup = null;
    _text = change.theirs!;
    _saved = change.theirs!;
    _revision = change.revision;
    _undo.clear();
    _redo.clear();
    _external = null;
    notifyListeners();
  }

  /// Saves [merged] — mine, theirs, or a hand merge — over the changed file.
  Future<WebworkFileSaveOutcome> saveMerged(String merged) async {
    final change = _external;
    if (change == null) return save();
    if (merged != _text) edit(merged, 'Merge with the file on disk');
    keepMine();
    return save();
  }

  /// Discards the unsaved edits.
  void discard() {
    _lastGroup = null;
    if (_text == _saved) return;
    _text = _saved;
    _undo.clear();
    _redo.clear();
    notifyListeners();
  }
}
