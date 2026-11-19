/// Probe 3, the first way: a TomSpecs document in its YAML form
/// (`*.tomspecs.yaml`) reviewed through its Markdown rendition. The rendition
/// is made in memory and shown in the route-2 view; a decision on one of its
/// blocks is written into the document value that holds the block, through
/// `tom_som_dart_runtime`, and the YAML is encoded again. No rendition file
/// is written.
library;

import 'package:tom_som_dart_runtime/tom_som_dart_runtime.dart';

import '../decisions.dart';
import 'md_review_engine.dart';

/// Where a block of the rendition lives in the document: a content value or
/// a form field.
class MdSpecValue {
  const MdSpecValue(this.path, [this.field]);

  final String path;
  final String? field;

  @override
  String toString() => field == null ? path : '$path / $field';
}

/// A loaded `*.tomspecs.yaml` and what was read with it.
class MdSpecYamlDocument {
  MdSpecYamlDocument._(
    this.model,
    this.root,
    this.tree,
    this.document,
    this.review,
    this.modelVersion,
  );

  final SpecModel model;
  final SpecRoot root;
  final SomMetaTree tree;
  final SpecDocument document;

  /// The file's `review:` pass, passed back unchanged on encode.
  final Map<dynamic, dynamic>? review;
  final String? modelVersion;

  /// Loads [yaml] against [model]; the root is the key under `document:`.
  static MdSpecYamlDocument load(SpecModel model, String yaml) {
    final m = RegExp(
      r'^document:\s*\n\s+(\S+)',
      multiLine: true,
    ).firstMatch(yaml);
    if (m == null) throw const FormatException('No `document:` pass.');
    final token = m.group(1)!;
    final root = model.roots.firstWhere(
      (r) => r.sectionId == token || r.type == token,
      orElse: () => throw FormatException('No root `$token` in the model.'),
    );
    final tree = buildSomMetaTree(model, rootType: root.type);
    final contents = SpecDocumentYaml.decode(yaml, tree);
    return MdSpecYamlDocument._(
      model,
      root,
      tree,
      contents.document,
      contents.review,
      contents.modelVersion,
    );
  }

  /// The document as YAML again.
  String yaml() => SpecDocumentYaml.encode(
    document: document,
    tree: tree,
    modelVersion: modelVersion,
    review: review,
  );

  /// The Markdown rendition, made in memory, with its heading map.
  SpecMarkdownRendition rendition() =>
      document.toMarkdownWithMap(model, rootType: root.type);

  /// Every value that holds text: content values and form fields.
  Iterable<(MdSpecValue, String)> values() sync* {
    for (final p in document.contentPaths) {
      final v = document.content(p);
      if (v != null) yield (MdSpecValue(p), v);
    }
    for (final p in document.formPaths) {
      for (final f in document.formFieldNames(p)) {
        final v = document.formField(p, f);
        if (v != null) yield (MdSpecValue(p, f), v);
      }
    }
  }

  /// The one value that holds [blockText] once, preferring values under
  /// [section] (the rendition's heading path for the block). Null when no
  /// value or more than one holds it: the block cannot be placed.
  MdSpecValue? valueOf(String blockText, {String? section}) {
    final hits = <MdSpecValue>[];
    for (final (where, text) in values()) {
      final first = text.indexOf(blockText);
      if (first >= 0 && text.indexOf(blockText, first + 1) < 0) hits.add(where);
    }
    if (hits.length == 1) return hits.single;
    if (section != null) {
      final under = hits
          .where((h) => h.path == section || h.path.startsWith('$section/'))
          .toList();
      if (under.length == 1) return under.single;
    }
    return null;
  }

  String _get(MdSpecValue v) =>
      (v.field == null
          ? document.content(v.path)
          : document.formField(v.path, v.field!)) ??
      '';

  void _set(MdSpecValue v, String text) => v.field == null
      ? document.setContent(v.path, text)
      : document.setFormField(v.path, v.field!, text);

  /// Writes [newBlockText] in place of [blockText] in the value holding it.
  DecisionResult replaceBlock(
    String blockText,
    String newBlockText, {
    String? section,
  }) {
    final where = valueOf(blockText, section: section);
    if (where == null) {
      return const DecisionResult.refused(
        'This block is not one document value; it cannot be written back.',
      );
    }
    _set(where, _get(where).replaceFirst(blockText, newBlockText));
    return DecisionResult.ok(newBlockText);
  }

  /// The decisions of the rendition's view, each on the value behind the
  /// block (the same engine as for a Markdown file).
  DecisionResult decide(
    String blockText,
    MdDecisionOnBlock decision, {
    String? section,
  }) {
    final r = decision(blockText);
    if (!r.ok) return r;
    return replaceBlock(blockText, r.text!, section: section);
  }

  /// The review annotations of the whole document, as the runtime reads
  /// them (for checking what was written).
  SpecReviewAnnotations get annotations => SpecReviewAnnotations(document);
}

/// A decision on one block's text: the engine's functions.
typedef MdDecisionOnBlock = DecisionResult Function(String blockText);

/// The block decisions of [md_review_engine.dart] as [MdDecisionOnBlock]s.
MdDecisionOnBlock mdAnswerDecision(String questionId, String answer) =>
    (text) => mdAnswer(text, questionId, answer);

/// The probe's YAML fixture: [yaml] (a document without annotations) with a
/// question, a marked change and a comment written into three of its prose
/// values through the runtime, and encoded again.
String mdAnnotatedSpecFixture(SpecModel model, String yaml) {
  final d = MdSpecYamlDocument.load(model, yaml);
  final notes = d.annotations;
  final prose = <String>[];
  for (final p in d.document.contentPaths) {
    final v = d.document.content(p) ?? '';
    final first = v.split('\n\n').first;
    if (first.length > 120 &&
        !first.contains('|') &&
        !first.startsWith('#') &&
        !first.startsWith('-') &&
        !first.contains('{') &&
        !first.contains('`')) {
      prose.add(p);
    }
    if (prose.length == 4) break;
  }
  if (prose.length < 4) {
    throw StateError('Too few prose values for the fixture.');
  }
  const at = '2026-11-19T10:00+01:00';
  notes.insertQuestion(
    path: prose[0],
    afterParagraph: 0,
    question: const SpecQuestionDraft(
      id: 'PQ-1',
      topic: 'scope',
      text: 'Is this paragraph complete?',
      options: ['yes', 'no, it needs another round'],
      recommendation: '',
      assumption: '',
      starred: false,
      recommended: 'a',
    ),
    at: at,
  );
  final changed = d.document.content(prose[1])!;
  final para = changed.split('\n\n').first;
  final words = para.split(' ');
  final edited = [
    ...words.take(words.length - 3),
    'within one second.',
  ].join(' ');
  notes.setMarked(
    path: prose[1],
    text: changed.replaceFirst(para, edited),
    author: 'bob',
    at: at,
  );
  notes.insertComment(
    path: prose[2],
    afterParagraph: 0,
    text: 'Which store is meant here?',
    author: 'alice',
    at: at,
  );
  return d.yaml();
}
