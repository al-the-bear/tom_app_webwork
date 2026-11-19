/// Probe 3 in the route-2 view: a `*.tomspecs.yaml` shown as its rendition,
/// every decision written back into the YAML (in memory; no rendition file).
library;

import 'dart:convert';

import 'package:flutter/foundation.dart' show FlutterError;
import 'package:flutter/services.dart';
import 'package:tom_som_dart_runtime/tom_som_dart_runtime.dart';

import '../decisions.dart';
import 'md_blocks.dart';
import 'md_browser_view.dart';
import 'md_spec_yaml.dart';

/// The timings of the last write-back, in milliseconds.
class MdSpecWriteTimings {
  double placeMs = 0;
  double encodeMs = 0;
  double renderMs = 0;

  Map<String, double> toJson() => {
    'placeMs': placeMs,
    'encodeMs': encodeMs,
    'renderMs': renderMs,
  };
}

/// A view controller over [document]'s rendition whose decisions go into
/// the document; [yaml] holds the YAML after the last write.
class MdSpecYamlSession {
  MdSpecYamlSession(this.document, {String author = 'probe'})
    : controller = MdBrowserController(author: author) {
    _rendition = document.rendition();
    yaml = document.yaml();
    controller.writer = _write;
    controller.load(_rendition.markdown);
  }

  final MdSpecYamlDocument document;
  final MdBrowserController controller;
  late SpecMarkdownRendition _rendition;
  late String yaml;
  final MdSpecWriteTimings last = MdSpecWriteTimings();

  /// The document path of the section a rendition line (0-based) is in.
  String? sectionAt(int line) => _rendition.pathAtLine(line + 1);

  DecisionResult _write(MdBlock block, String newText) {
    var sw = Stopwatch()..start();
    final placed = document.replaceBlock(
      block.text,
      newText,
      section: sectionAt(block.startLine),
    );
    last.placeMs = sw.elapsedMicroseconds / 1000;
    if (!placed.ok) return placed;
    sw = Stopwatch()..start();
    yaml = document.yaml();
    last.encodeMs = sw.elapsedMicroseconds / 1000;
    sw = Stopwatch()..start();
    _rendition = document.rendition();
    last.renderMs = sw.elapsedMicroseconds / 1000;
    return DecisionResult.ok(_rendition.markdown);
  }
}

/// The TomSpecs model and the annotated sample from the probe's assets
/// (`tool/copy_spec.sh` copies them), or null when they are not there.
Future<(SpecModel, String)?> mdLoadSpecAssets() async {
  try {
    final model = SpecModel.fromJson(
      jsonDecode(await rootBundle.loadString('assets/spec/spec_model.json'))
          as Map<String, dynamic>,
    );
    final sample = await rootBundle.loadString(
      'assets/spec/sample.tomspecs.yaml',
    );
    return (model, mdAnnotatedSpecFixture(model, sample));
  } on FlutterError {
    return null;
  }
}
