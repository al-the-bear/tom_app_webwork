/// The D34 §4.4 corpus: loading the data file and building each row's
/// fixture. Shared by the differential suite and the §4.5 benchmark, which
/// reports the suite's verdict as gate G5.
library;

import 'dart:io';

import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:yaml/yaml.dart';

const _idRoot = '00000000-0000-4000-8000-0000000d3400';
const _idMain = '00000000-0000-4000-8000-0000000d3401';
const _idOther = '00000000-0000-4000-8000-0000000d3402';
const _idProse = '00000000-0000-4000-8000-0000000d3403';
const _idExtRoot = '00000000-0000-4000-8000-0000000d3410';
const _idExt = '00000000-0000-4000-8000-0000000d3411';
const _idMissing = '00000000-0000-4000-8000-0000000dffff';
const _extLocator = 'book.webwork';

/// One row of the corpus.
final class D34Case {
  final String id;
  final String cls;
  final String? kind;
  final String? formula;
  final String target;
  final Map<String, Object?> cells;
  final FormulaValue expected;

  const D34Case({
    required this.id,
    required this.cls,
    required this.kind,
    required this.formula,
    required this.target,
    required this.cells,
    required this.expected,
  });
}

/// The corpus file, parsed.
final class D34Corpus {
  final Map<String, Object?> base;
  final Map<String, Object?> other;
  final Map<String, Object?> ext;
  final List<D34Case> cases;

  D34Corpus._(this.base, this.other, this.ext, this.cases);

  factory D34Corpus.load(File file) {
    final raw = _plain(loadYaml(file.readAsStringSync())) as Map;
    Map<String, Object?> cells(Object? value) =>
        value == null ? {} : _expand(Map<String, Object?>.from(value as Map));
    return D34Corpus._(
      cells(raw['base']),
      cells(raw['other']),
      cells(raw['ext']),
      [
        for (final row in raw['cases'] as List)
          _case(Map<String, Object?>.from(row as Map), cells),
      ],
    );
  }

  static D34Case _case(
    Map<String, Object?> row,
    Map<String, Object?> Function(Object?) cells,
  ) {
    final formula = row['formula'] as String?;
    return D34Case(
      id: row['id']! as String,
      cls: row['class']! as String,
      kind: row['kind'] as String?,
      formula: formula == null ? null : _substitute(formula),
      target: (row['target'] as String?) ?? 'Z1',
      cells: cells(row['cells']),
      expected: _expected(Map<String, Object?>.from(row['expected']! as Map)),
    );
  }

  /// [row] evaluated by [backend] through the real scheduler — the computed
  /// value of its target cell.
  FormulaValue evaluate(D34Case row, FormulaEvaluationBackend backend) {
    final main = {
      ...base,
      ...row.cells,
      if (row.formula != null) row.target: {'formula': row.formula},
    };
    final document = WebworkDocument(rootId: _idRoot)
      ..adoptSection(WebworkSection(
        id: _idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: const [
          WebworkChild(ref: WebworkRef(sectionId: _idMain)),
          WebworkChild(ref: WebworkRef(sectionId: _idOther)),
          WebworkChild(ref: WebworkRef(sectionId: _idProse)),
        ],
      ))
      ..adoptSection(_sheet(_idMain, 'Main', main))
      ..adoptSection(_sheet(_idOther, 'Other', other))
      ..adoptSection(WebworkSection(
        id: _idProse,
        headline: 'Prose',
        type: WebworkSectionType.text,
      ));
    final book = WebworkDocument(rootId: _idExtRoot)
      ..adoptSection(WebworkSection(
        id: _idExtRoot,
        headline: 'Book',
        type: WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef(sectionId: _idExt))],
      ))
      ..adoptSection(_sheet(_idExt, 'Ext', ext));
    final engine = SheetEngine.forSection(
      document.sections[_idMain]!,
      resolver: WebworkOpenDocuments({_extLocator: book}),
      backend: backend,
    );
    return engine.valueOf(CellAddress.parse(row.target));
  }
}

WebworkSection _sheet(String id, String headline, Map<String, Object?> cells) =>
    WebworkSection(
      id: id,
      headline: headline,
      type: WebworkSectionType.spreadsheet,
      content: {
        'columns': const <Object?>[],
        'cells': cells,
      },
    );

/// `{other}` and its siblings → the unified reference each names.
String _substitute(String text) => text
    .replaceAll('{other}', '#$_idOther')
    .replaceAll('{prose}', '#$_idProse')
    .replaceAll('{ext}', '$_extLocator#$_idExt')
    .replaceAll('{missing}', '#$_idMissing');

Map<String, Object?> _expand(Map<String, Object?> cells) => {
      for (final entry in cells.entries)
        entry.key: {
          for (final field in (entry.value! as Map).entries)
            field.key as String: field.value is String
                ? _substitute(field.value as String)
                : field.value,
        },
    };

FormulaValue _expected(Map<String, Object?> spec) {
  if (spec.length != 1) {
    throw FormatException('An expected value has exactly one key: $spec');
  }
  final MapEntry(:key, :value) = spec.entries.single;
  return switch (key) {
    'number' => FormulaNumber(value! as num),
    'text' => FormulaText(value! as String),
    'boolean' => FormulaBoolean(value! as bool),
    'blank' => FormulaBlank.instance,
    'error' => FormulaError(FormulaErrorCode.fromToken(value! as String)!),
    _ => throw FormatException('Unknown expected kind "$key"'),
  };
}

Object? _plain(Object? value) => switch (value) {
      YamlMap() => {
          for (final entry in value.entries)
            entry.key.toString(): _plain(entry.value),
        },
      YamlList() => [for (final entry in value) _plain(entry)],
      _ => value,
    };
