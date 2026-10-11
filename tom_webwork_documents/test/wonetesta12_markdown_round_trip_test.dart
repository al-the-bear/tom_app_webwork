/// wonetesta12 — D36 §8.2: a Markdown file through the D6 block model and
/// back. Editing in the rendered view is offered exactly when the result is
/// the file, byte for byte; otherwise the first construct that would change
/// is named.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_documents/tom_webwork_documents.dart';

void main() {
  group('WONETESTA12-RT round trip', () {
    test('WONETESTA12-RT1: ordinary prose survives byte for byte [1011]', () {
      for (final file in [
        '# Title\n\nA paragraph.\n',
        '## H2\n\nText with `code`, **bold** and a [link](other.md).\n',
        '- one\n- two\n',
        '1. one\n2. two\n3. three\n',
        '- [ ] open\n- [x] done\n',
        '> a quotation\n',
        'Plain\n',
      ]) {
        final r = webworkMarkdownRoundTrip(file);
        expect(r.identical, isTrue, reason: '$file -> ${r.result}');
        expect(r.result, file);
      }
    });

    test('WONETESTA12-RT2: a file that would change names the construct and '
        'its line [1011]', () {
      final cases = {
        '---\ntitle: x\n---\n\n# H\n': (1, 'front matter'),
        '<!-- docspec: quest-overview/1.0 -->\n# H\n': (1, 'an HTML comment'),
        '# T\n\n| a | b |\n| :-- | --: |\n| 1 | 2 |\n': (3, 'a table row'),
        '# T\n\n```dart\nprint(1);\n```\n': (3, 'a fenced code block'),
        '# T\n\nSee [the spec][spec].\n\n[spec]: spec.md\n':
            (3, 'a reference-style link'),
        '# T\n\nA paragraph with *emphasis*.\n':
            (3, 'emphasis written with * or __'),
        '# T\n\n* star\n* list\n': (3, 'a list item marked with * or +'),
        '# T\r\n\r\nText\r\n': (1, 'Windows line endings (CRLF)'),
        '# Title\n\nNo final newline': (3, 'the end of the file'),
      };
      cases.forEach((file, expected) {
        final r = webworkMarkdownRoundTrip(file);
        expect(r.identical, isFalse, reason: file);
        expect((r.line, r.construct), expected, reason: '$file -> ${r.result}');
      });
    });

    test('WONETESTA12-RT3: the writer keeps the common list style [1011]', () {
      final doc = webworkDocumentFromMarkdown('# T\n\n- a\n- b\n\n1. x\n2. y\n');
      expect(webworkMarkdownFromDocument(doc), '# T\n\n- a\n- b\n\n1. x\n2. y\n');
    });
  });
}
