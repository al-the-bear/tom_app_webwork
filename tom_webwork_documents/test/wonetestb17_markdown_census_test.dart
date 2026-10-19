/// wonetestb17 — D36 §8.2: how many Markdown files of a folder round-trip.
///
/// A measurement, not a check: it runs only when `WEBWORK_MARKDOWN_CENSUS`
/// names a folder — a copy of the documents to be measured — and prints how
/// many of its `*.md` files come back byte for byte, and what stops the rest.
///
///   WEBWORK_MARKDOWN_CENSUS=/path/to/copy flutter test \
///     test/wonetestb17_markdown_census_test.dart
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';

void main() {
  final folder = Platform.environment['WEBWORK_MARKDOWN_CENSUS'];
  test('WONETESTB17-CENSUS: the share of a folder\'s Markdown files that '
      'round-trip [1019]', () {
    final files = Directory(folder!)
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.md'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    var identical = 0;
    final refused = <String, int>{};
    for (final file in files) {
      final String text;
      try {
        text = file.readAsStringSync();
      } on FileSystemException {
        refused['not UTF-8'] = (refused['not UTF-8'] ?? 0) + 1;
        continue;
      }
      if (Platform.environment['WEBWORK_MARKDOWN_CENSUS_TRACE'] != null) {
        // ignore: avoid_print
        print('CENSUS file ${file.path} (${text.length} chars)');
      }
      final watch = Stopwatch()..start();
      final r = webworkMarkdownRoundTrip(text);
      if (Platform.environment['WEBWORK_MARKDOWN_CENSUS_TRACE'] != null) {
        // ignore: avoid_print
        print('CENSUS took ${watch.elapsedMilliseconds} ms');
      }
      if (r.identical) {
        identical++;
      } else {
        refused[r.construct!] = (refused[r.construct!] ?? 0) + 1;
      }
    }
    final share = files.isEmpty ? 0 : 100 * identical / files.length;
    // ignore: avoid_print
    print('CENSUS ${files.length} files, $identical round-trip '
        '(${share.toStringAsFixed(1)} %)');
    final reasons = refused.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    for (final e in reasons) {
      // ignore: avoid_print
      print('CENSUS refused ${e.value}: ${e.key}');
    }
  }, skip: folder == null ? 'set WEBWORK_MARKDOWN_CENSUS to a folder' : null,
      timeout: const Timeout(Duration(minutes: 10)));
}
