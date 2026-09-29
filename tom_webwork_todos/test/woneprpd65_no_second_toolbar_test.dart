/// woneprpd65 — this content package ships no formatting surface of its own.
///
/// D6 §4: the shell icon bar's formatting group is the single rich-text
/// toolbar, and a content type MUST NOT ship a second one. The editor package
/// offers several that are one line to switch on, and each would put the
/// controls somewhere else for this one type. The source is read.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('WONEPRPD65-S: no toolbar of the editor package is built here [0930]',
      () {
    final sources = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .toList();
    expect(sources, isNotEmpty);

    const surfaces = [
      'FloatingToolbar',
      'MobileToolbar',
      'MobileFloatingToolbar',
      'DesktopFloatingToolbar',
      'floatingToolbarItems',
      'ToolbarItem',
    ];
    for (final file in sources) {
      final code = file
          .readAsLinesSync()
          .where((line) => !line.trimLeft().startsWith('//'))
          .join('\n');
      for (final surface in surfaces) {
        expect(code, isNot(contains(RegExp('\\b$surface\\b'))),
            reason: '${file.path} names $surface');
      }
    }
  });
}
