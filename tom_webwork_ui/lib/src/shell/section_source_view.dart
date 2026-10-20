import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

/// A source edit the shell will not apply, with the reason it states inline.
///
/// The model is untouched whenever one is thrown: every check runs before the
/// first write, and the write itself is one group that rolls back as a whole.
class WebworkSourceEditRefused implements Exception {
  final String reason;

  const WebworkSourceEditRefused(this.reason);

  @override
  String toString() => 'WebworkSourceEditRefused: $reason';
}

/// The editable part of [section]'s canonical §3.4 fragment: every field but
/// `id`, in the codec's field order and spelling.
///
/// The `id:` line is withheld because the source view shows it as a fixed,
/// read-only line above the editor (D4 §1.3: identity is never hand-edited).
/// Withholding it from the text, rather than showing it in the text and
/// refusing a change to it, means there is nothing in the editable region a
/// user can type that would have to be refused for being an identity edit.
/// Built from the same [WebworkSectionCodec.toMap] that writes the part, so
/// what a user edits is byte-for-byte what is stored, minus that one line.
String webworkSectionSourceText(WebworkSection section) {
  final map = const WebworkSectionCodec().toMap(section)..remove('id');
  return tomEmitYamlDocument(
    map,
    blockScalarPath: section.type == WebworkSectionType.script
        ? WebworkSectionCodec.scriptSourcePath
        : null,
  );
}

/// Validates [text] as the editable fragment of [sectionId] in [document] and
/// applies it through the D2 §2.3 mutation API as **one** undo entry.
///
/// Throws [WebworkSourceEditRefused] — with the model unchanged — when:
///
/// * the section is a password section (D4 §1.3: it has no source view), or
///   an opaque one (D6 §1: it is kept as it was read);
/// * [text] is not a well-formed YAML mapping, or the codec's decode rejects
///   it (a missing or wrongly shaped field, a `$ref` outside the §4.1
///   grammar, a tab in a block scalar's indentation);
/// * it names an `id` other than the section's own, or changes `type`,
///   `created`, `modified` or `source`;
/// * a category name breaks the D2 §3.2 rule;
/// * the result would not survive the §3.4 round trip, which is the test a
///   writer applies before persisting a part.
///
/// Validation is the codec's decode and round trip, not the published JSON
/// schema: the schema is a test-time artefact of `app_webwork/.tom/`, the
/// codec is what every store reads a part with, and the core suite already
/// validates codec output against that schema (WONECODEPRP3). A fragment the
/// stores would refuse to read is refused here; one they would read is not.
void webworkApplySectionSource(
  WebworkDocument document,
  String sectionId,
  String text,
) {
  const codec = WebworkSectionCodec();
  final section =
      document.sections[sectionId] ??
      (throw const WebworkSourceEditRefused(
        'This section is no longer in the document.',
      ));
  if (section.type == WebworkSectionType.password) {
    throw const WebworkSourceEditRefused(
      'A password section has no source view.',
    );
  }
  if (section.isOpaque) {
    throw WebworkSourceEditRefused(
      'This section is of the type "${section.typeName}", which this version '
      'of Webwork does not know. It is kept exactly as it was read and cannot '
      'be edited here.',
    );
  }

  final Map<String, Object?> edited;
  try {
    edited = codec.decodeMap(text);
  } on WebworkBlockScalarTabException catch (e) {
    throw WebworkSourceEditRefused(
      'Line ${e.line}: ${WebworkBlockScalarTabException.cause}.',
    );
  } on WebworkFormatException catch (e) {
    throw WebworkSourceEditRefused(_sentence(e.message));
  }

  if (edited.containsKey('id')) {
    final id = edited['id'];
    if (id is! String || webworkCanonicalSectionId(id) != section.id) {
      throw const WebworkSourceEditRefused(
        'The id is read-only: a section\'s identity is never edited.',
      );
    }
  }
  if (edited['type'] != section.type.name) {
    throw WebworkSourceEditRefused(
      'The type cannot be changed here (it is ${section.type.name}). '
      'Changing a section\'s type converts its content, which the '
      'structure actions do.',
    );
  }
  for (final (key, stamp) in [
    ('created', section.created),
    ('modified', section.modified),
  ]) {
    final value = edited[key];
    if (value is! String || DateTime.tryParse(value) != stamp) {
      throw WebworkSourceEditRefused(
        '"$key" is stamped by Webwork and cannot be edited.',
      );
    }
  }

  // §3.1 field 11 is shown and never edited here. The anchor is how the
  // connector that ingested the section finds its source again (D17 §4.3);
  // a hand edit would silently detach it, and a re-anchoring is the
  // connector's `updateSource`, not a keystroke.
  if (edited['source'] != section.source) {
    throw const WebworkSourceEditRefused(
      'The source anchor is set by the import that created this section and '
      'cannot be edited here.',
    );
  }

  final WebworkSection candidate;
  try {
    candidate = codec.fromMap({'id': section.id, ...edited..remove('id')});
    const WebworkCategoryResolver().apply(candidate.categories, const {});
    codec.encodeChecked(candidate);
  } on WebworkFormatException catch (e) {
    throw WebworkSourceEditRefused(_sentence(e.message));
  } on FormatException catch (e) {
    throw WebworkSourceEditRefused(_sentence(e.message));
  }

  try {
    document.runGroup('Edit source', () {
      document
        ..updateHeadline(section.id, candidate.headline)
        ..updateCategories(section.id, candidate.categories)
        ..updateContent(section.id, candidate.content)
        ..setChildren(section.id, candidate.children)
        ..updatePresentation(section.id, candidate.presentation)
        ..updateTemplate(section.id, candidate.template);
    });
  } on ArgumentError catch (e) {
    throw WebworkSourceEditRefused(_sentence('${e.message}'));
  } on StateError catch (e) {
    throw WebworkSourceEditRefused(_sentence(e.message));
  }
}

String _sentence(String message) {
  final text = message.trim();
  if (text.isEmpty) return 'The source is not a valid section.';
  final capital = text[0].toUpperCase() + text.substring(1);
  return capital.endsWith('.') ? capital : '$capital.';
}

/// The §1.3 source view of one tab: the section's canonical fragment in a
/// plain-text editor, with its `id:` line fixed above it.
///
/// **Applied on commit**, never per keystroke: on blur, on the Apply button,
/// and on Ctrl/Cmd-Enter. A per-keystroke apply would put every half-typed
/// state through validation and fill the undo history with them; a commit is
/// one entry, which is what [webworkApplySectionSource] records.
///
/// While the user has no pending edit the text follows the model, so a change
/// made in the rendered half of a split — or by undo, a merge, another pane —
/// shows here at once. A pending edit is never overwritten underneath the
/// user; Revert discards it.
class WebworkSectionSourceView extends StatefulWidget {
  final WebworkDocument document;
  final WebworkSection section;

  const WebworkSectionSourceView({
    super.key,
    required this.document,
    required this.section,
  });

  @override
  State<WebworkSectionSourceView> createState() =>
      _WebworkSectionSourceViewState();
}

class _WebworkSectionSourceViewState extends State<WebworkSectionSourceView> {
  late final TextEditingController _text;
  final FocusNode _focus = FocusNode();

  /// The canonical text last loaded from the model; [_text] differs from it
  /// exactly when the user has a pending edit.
  late String _synced;
  String? _error;
  StreamSubscription<WebworkChangeEvent>? _changes;

  bool get _pending => _text.text != _synced;

  /// True while the text is being set from the model rather than typed, so
  /// [_onTyped] does not schedule a rebuild from inside one.
  bool _loading = false;

  void _load(String text) {
    _loading = true;
    _text.text = text;
    _loading = false;
  }

  @override
  void initState() {
    super.initState();
    _synced = webworkSectionSourceText(widget.section);
    _text = TextEditingController(text: _synced)..addListener(_onTyped);
    _focus.addListener(_onFocus);
    _listen();
  }

  @override
  void didUpdateWidget(WebworkSectionSourceView old) {
    super.didUpdateWidget(old);
    if (!identical(old.document, widget.document)) _listen();
    if (!identical(old.section, widget.section)) {
      _error = null;
      _synced = webworkSectionSourceText(widget.section);
      _load(_synced);
    } else {
      _follow();
    }
  }

  void _listen() {
    unawaited(_changes?.cancel());
    _changes = widget.document.changes.listen((event) {
      if (event.sectionId == widget.section.id && mounted) {
        setState(_follow);
      }
    });
  }

  /// Takes the model's current fragment, unless the user is mid-edit.
  void _follow() {
    final current = webworkSectionSourceText(widget.section);
    if (current == _synced) return;
    final hadEdit = _pending;
    _synced = current;
    if (!hadEdit) _load(current);
  }

  void _onTyped() {
    // Rebuilds the Apply/Revert enablement; an error stays until the next
    // commit, so a user fixing it can still read what was wrong.
    if (mounted && !_loading) setState(() {});
  }

  void _onFocus() {
    if (!_focus.hasFocus) _commit();
  }

  void _commit() {
    if (!_pending) {
      if (_error != null) setState(() => _error = null);
      return;
    }
    try {
      webworkApplySectionSource(widget.document, widget.section.id, _text.text);
      setState(() {
        _error = null;
        _synced = webworkSectionSourceText(widget.section);
        _load(_synced);
      });
    } on WebworkSourceEditRefused catch (e) {
      setState(() => _error = e.reason);
    }
  }

  void _revert() => setState(() {
    _error = null;
    _load(_synced);
  });

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  /// Below this width the Revert and Apply commands are drawn as icons.
  static const double _labelledCommandsFloor = 280;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mono = theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace');
    return Column(
      key: const Key('webwork-source-view'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 0),
          // A side-by-side half of a narrow pane is a few hundred pixels: the
          // two commands drop their labels there rather than push the id off
          // the row and the row past its edge.
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < _labelledCommandsFloor;
              return Row(
                children: [
                  Tooltip(
                    message: 'The id is read-only: identity is never hand-edited',
                    child: Icon(
                      Icons.lock_outline,
                      size: 14,
                      color: theme.disabledColor,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'id: ${widget.section.id}',
                      key: const Key('webwork-source-id'),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: mono?.copyWith(color: theme.disabledColor),
                    ),
                  ),
                  if (compact) ...[
                    IconButton(
                      key: const Key('webwork-source-revert'),
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Revert',
                      onPressed: _pending ? _revert : null,
                      icon: const Icon(Icons.undo, size: 18),
                    ),
                    IconButton(
                      key: const Key('webwork-source-apply'),
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Apply',
                      onPressed: _pending ? _commit : null,
                      icon: const Icon(Icons.check, size: 18),
                    ),
                  ] else ...[
                    TextButton(
                      key: const Key('webwork-source-revert'),
                      onPressed: _pending ? _revert : null,
                      child: const Text('Revert'),
                    ),
                    TextButton(
                      key: const Key('webwork-source-apply'),
                      onPressed: _pending ? _commit : null,
                      child: const Text('Apply'),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
        if (_error case final error?)
          Container(
            key: const Key('webwork-source-error'),
            margin: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            padding: const EdgeInsets.all(8),
            color: theme.colorScheme.errorContainer,
            child: Text(
              'Not applied — $error',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onErrorContainer,
              ),
            ),
          ),
        Expanded(
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.enter, control: true):
                  _commit,
              const SingleActivator(LogicalKeyboardKey.enter, meta: true):
                  _commit,
            },
            child: TextField(
              key: const Key('webwork-source-editor'),
              controller: _text,
              focusNode: _focus,
              // An opaque section is shown, never edited (D6 §1).
              readOnly: widget.section.isOpaque,
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              keyboardType: TextInputType.multiline,
              style: mono,
              decoration: const InputDecoration(
                border: InputBorder.none,
                contentPadding: EdgeInsets.fromLTRB(12, 4, 12, 12),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
