/// The **write** direction of the per-type text seam: where AI-generated plain
/// text lands in a section body (D13 §5.1).
///
/// D5 §7 already has the read direction — every section type contributes its
/// own projection to plain text through a registry that is *total* over
/// `WebworkSectionType.values`, so a missing type raises rather than emitting
/// an empty section. Generation needs the inverse, and it gets the same
/// treatment for the same reason: a default branch here would silently write
/// text into a body shape it does not fit.
///
/// The registry differs from the projection registry in one way that is a fact
/// about the domain rather than a convenience. §5.1 says generation "targets
/// the type's **text-bearing fields only**", and three of the nine types have
/// none — a spreadsheet's cells, a calendar's appointments and a container's
/// children are all structure, not prose. Those types map to **null**, and null
/// is the explicit declaration "this type accepts no generated text", not a
/// gap: [webworkSectionAcceptsGeneratedText] is what the shell asks before it
/// offers the action, so an unaccepting type shows no affordance at all rather
/// than one that fails when pressed (§8).
///
/// A `password` section maps to null for a stronger reason than shape. §4 makes
/// the exclusion structural, so there must be no code path that writes a model
/// answer into one — the same rule that makes `webworkSectionPlainText` return
/// the empty string for a password however it is asked.
library;

import 'package:uuid/uuid.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

import '../model/rich_text_sets.dart';
import '../model/document.dart';
import '../model/mutation.dart';
import '../model/rich_text.dart';
import '../model/script.dart';
import '../model/section.dart';
import '../model/todo_list.dart';

/// Appends [text] to [section]'s text-bearing body, in the body's own shape,
/// returning the D2 §7 inverse the §2.3 write recorded.
typedef WebworkGeneratedTextApplier = WebworkSectionEdit? Function(
  WebworkSection section,
  String text,
);

const _uuid = Uuid();

/// The undo-entry label every generation carries. One label, because §5.1 is
/// one action however many body shapes it has to reach.
const _label = 'Generate content';

/// The per-type appliers, **total** over [WebworkSectionType.values]. A null
/// value means the type has no text-bearing body (see the library doc).
Map<WebworkSectionType, WebworkGeneratedTextApplier?>
    webworkDefaultGeneratedTextAppliers() => const {
          WebworkSectionType.text: _applyToRichText,
          WebworkSectionType.todo: _applyToTodo,
          WebworkSectionType.script: _applyToScript,
          WebworkSectionType.spreadsheet: null,
          WebworkSectionType.kanban: null,
          WebworkSectionType.calendar: null,
          WebworkSectionType.container: null,
          WebworkSectionType.dataset: null,
          WebworkSectionType.password: null,
          // An opaque section is never edited (D6 §1).
          WebworkSectionType.unknown: null,
        };

/// Whether generated text has anywhere to land in a [type] body.
///
/// The shell's gate for offering §5.1 at all. Raises on a type the registry
/// does not name, because a new section type that nobody decided about is a
/// bug, not a default.
bool webworkSectionAcceptsGeneratedText(WebworkSectionType type) {
  final appliers = webworkDefaultGeneratedTextAppliers();
  if (!appliers.containsKey(type)) {
    throw StateError('No generated-text rule for section type ${type.name}');
  }
  return appliers[type] != null;
}

/// Appends [text] to [section]'s body, returning the D2 §7 inverse.
///
/// Throws when the type accepts none — callers gate on
/// [webworkSectionAcceptsGeneratedText] first, and reaching here without it is
/// a programming error rather than a user-facing condition.
WebworkSectionEdit? webworkApplyGeneratedText(
  WebworkSection section,
  String text,
) {
  final applier = webworkDefaultGeneratedTextAppliers()[section.type];
  if (applier == null) {
    throw StateError(
      'Section type ${section.type.name} accepts no generated text',
    );
  }
  return applier(section, text);
}

/// Splits a model answer into the units a body appends one at a time.
///
/// Blank lines are separators, not content: a model that formats its answer as
/// paragraphs would otherwise produce empty blocks between them.
List<String> webworkGeneratedTextLines(String text) => [
      for (final line in text.split('\n'))
        if (line.trim().isNotEmpty) line.trim(),
    ];

/// C1 `text` (D6): one paragraph block per line, appended to `content.blocks`.
///
/// The block is written in the stored `appflowy-doc/1` shape directly rather
/// than through `tom_webwork_documents`' codec, for the reason
/// [WebworkRichTextCodec] reads it directly: the stored tree is the normative
/// body, and core may not depend on the widget package that bridges it to the
/// editor.
WebworkSectionEdit? _applyToRichText(WebworkSection section, String text) {
  final blocks = section.content['blocks'];
  final list = blocks is List ? List<Object?>.of(blocks) : <Object?>[];
  for (final line in webworkGeneratedTextLines(text)) {
    list.add({
      'id': _uuid.v4(),
      'type': WebworkBlockType.paragraph.wire,
      'data': {
        'delta': [
          {'insert': line},
        ],
      },
    });
  }
  return webworkWriteContent(
    section,
    {
      ...section.content,
      'format': section.content['format'] ?? webworkDocFormat,
      'blocks': list,
    },
    label: _label,
  );
}

/// C3 `todo` (D8): one item per line, appended to `content.items`.
///
/// Built through [WebworkTodoCodec] rather than as raw maps so the wire shape
/// is the codec's — a hand-written item map would be a second encoding of the
/// D8 §2.1 schema, and the first one to drift.
WebworkSectionEdit? _applyToTodo(WebworkSection section, String text) {
  const codec = WebworkTodoCodec();
  final list = codec.listFromSection(section);
  for (final line in webworkGeneratedTextLines(text)) {
    list.items.add(TomItem(id: _uuid.v4(), headline: line));
  }
  return codec.storeListInSection(section, list, label: _label);
}

/// C9 `script` (D33): appended to `content.source`, then normalized (§2.4) —
/// generated text is the writer most likely to carry `\r\n` or tab indents.
///
/// Not line-split: source is one text, and splitting it would lose the blank
/// lines that separate its declarations.
WebworkSectionEdit? _applyToScript(WebworkSection section, String text) {
  final source = section.content['source'];
  final existing = source is String ? source : '';
  final joined = existing.isEmpty ? text : '$existing\n$text';
  return webworkWriteContent(
    section,
    {
      ...section.content,
      'source': webworkNormalizeScriptSource(joined),
    },
    label: _label,
  );
}
