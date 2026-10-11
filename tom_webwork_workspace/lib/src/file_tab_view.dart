/// The body of a file tab (D36 §5.3): the file's kind decided, its editor
/// built, or — where this build has none — the text shown read-only with the
/// sentence that says so. A binary file is refused with its reason.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'file_tree.dart';

/// D36 §6.5: larger than this opens read-only.
const int webworkReadOnlyAbove = 2 * 1024 * 1024;

/// D36 §6.5: larger than this is not opened.
const int webworkRefuseAbove = 50 * 1024 * 1024;

/// The sentence §5.3 gives a file whose kind has no editor in this build.
const String webworkNoEditorSentence =
    'No editor for this kind of file in this build — shown read-only.';

/// Decodes [bytes] as the file's own encoding: UTF-16 with a byte-order mark,
/// else UTF-8 (a UTF-8 BOM dropped from the display), else Latin-1 — the last
/// read-only (D36 §6.5). Answers the text and whether it is the file's own.
({String text, bool faithful}) webworkDecodeText(List<int> bytes) {
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    return (text: _utf16(bytes.sublist(2), littleEndian: true), faithful: true);
  }
  if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    return (text: _utf16(bytes.sublist(2), littleEndian: false), faithful: true);
  }
  var body = bytes;
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    body = bytes.sublist(3);
  }
  try {
    return (text: utf8.decode(body), faithful: true);
  } on FormatException {
    return (text: latin1.decode(body), faithful: false);
  }
}

String _utf16(List<int> bytes, {required bool littleEndian}) {
  final units = <int>[];
  for (var i = 0; i + 1 < bytes.length; i += 2) {
    units.add(littleEndian
        ? bytes[i] | (bytes[i + 1] << 8)
        : (bytes[i] << 8) | bytes[i + 1]);
  }
  return String.fromCharCodes(units);
}

/// A file tab's body over [tree].
class WebworkFileTabView extends StatefulWidget {
  final WebworkFileTab tab;
  final WebworkFileTree tree;

  /// Rebuilds the body when it notifies — the browser, after a watch event,
  /// so a file changed on disk is shown as it is now.
  final Listenable? changes;

  const WebworkFileTabView({
    super.key,
    required this.tab,
    required this.tree,
    this.changes,
  });

  @override
  State<WebworkFileTabView> createState() => _FileTabViewState();
}

/// What reading the file found.
sealed class _Loaded {
  const _Loaded();
}

class _Missing extends _Loaded {
  const _Missing();
}

class _TooLarge extends _Loaded {
  final int size;
  const _TooLarge(this.size);
}

class _Binary extends _Loaded {
  const _Binary();
}

class _Text extends _Loaded {
  final String text;

  /// Why the text is read-only beyond having no editor, or null.
  final String? why;
  final WebworkFileRevision revision;
  const _Text(this.text, this.revision, {this.why});
}

class _Failed extends _Loaded {
  final Object error;
  const _Failed(this.error);
}

class _FileTabViewState extends State<WebworkFileTabView> {
  _Loaded? _loaded;
  int _reads = 0;

  @override
  void initState() {
    super.initState();
    widget.changes?.addListener(_onChange);
    unawaited(_reload());
  }

  void _onChange() => unawaited(_reload());

  @override
  void didUpdateWidget(WebworkFileTabView old) {
    super.didUpdateWidget(old);
    if (old.changes != widget.changes) {
      old.changes?.removeListener(_onChange);
      widget.changes?.addListener(_onChange);
    }
    if (!old.tab.sameFile(widget.tab)) unawaited(_reload());
  }

  @override
  void dispose() {
    widget.changes?.removeListener(_onChange);
    super.dispose();
  }

  Future<void> _reload() async {
    final read = ++_reads;
    final loaded = await _load();
    if (!mounted || read != _reads) return;
    final previous = _loaded;
    // A rebuild for a change elsewhere leaves an unchanged file alone.
    if (previous is _Text &&
        loaded is _Text &&
        previous.revision == loaded.revision) {
      return;
    }
    setState(() => _loaded = loaded);
  }

  Future<_Loaded> _load() async {
    final path = widget.tab.path;
    try {
      final entry = await widget.tree.stat(path);
      if (entry == null) return const _Missing();
      if (entry.size > webworkRefuseAbove) return _TooLarge(entry.size);
      final content = await widget.tree.read(path);
      final kind = webworkFileKindOf(widget.tab.name, head: content.bytes);
      if (kind == WebworkFileKind.binary) return const _Binary();
      final decoded = webworkDecodeText(content.bytes);
      return _Text(
        decoded.text,
        content.revision,
        why: entry.size > webworkReadOnlyAbove
            ? 'This file is larger than 2 MiB and is shown read-only.'
            : !decoded.faithful
                ? 'This file is not UTF-8 or UTF-16 and is shown read-only, '
                    'as Latin-1.'
                : null,
      );
    } on Object catch (error) {
      return _Failed(error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final kind = webworkFileKindOf(widget.tab.name);
    if (kind != null && kind != WebworkFileKind.text) {
      final editor = app.fileEditors.builderFor(kind);
      if (editor != null) return editor(context, widget.tab);
    }
    final theme = Theme.of(context);
    Widget notice(String text) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(text,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium),
          ),
        );
    return switch (_loaded) {
      null => const Center(child: CircularProgressIndicator()),
      _Missing() => notice('Deleted on disk: "${widget.tab.path}" is no longer '
          'in ${widget.tab.root}.'),
      _TooLarge(:final size) => notice('This file is '
          '${(size / (1024 * 1024)).toStringAsFixed(1)} MiB; files larger than '
          '50 MiB are not opened.'),
      _Binary() => notice('This is not a text file, and Webwork has no editor '
          'for it.'),
      _Failed(:final error) => notice('This file could not be read: $error'),
      _Text(:final text, :final why) => Column(
          key: const Key('webwork-file-fallback'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: theme.colorScheme.surfaceContainerHighest,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Text(
                why ?? webworkNoEditorSentence,
                style: theme.textTheme.labelMedium,
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: SelectableText(
                  text,
                  key: const Key('webwork-file-text'),
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(fontFamily: 'monospace'),
                ),
              ),
            ),
          ],
        ),
    };
  }
}
