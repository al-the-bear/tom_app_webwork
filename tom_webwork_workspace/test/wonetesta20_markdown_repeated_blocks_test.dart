/// wonetesta20 — found by the quest view's goldens: a Markdown file with two
/// code blocks threw "Duplicate keys found", every code block, table, comment
/// and image having carried one constant key. Each now carries its own.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_workspace/tom_webwork_workspace.dart';

const String _doc = '''
<!-- one -->

Between.

<!-- two -->

```dart
a();
```

```json
{}
```

| a | b |
|---|---|
| 1 | 2 |

| c |
|---|
| 3 |

![x](missing-1.png)
![y](missing-2.png)
''';

void main() {
  testWidgets('WONETESTA20-M1: two of every keyed block render, each with '
      'its own key [1012]', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: WebworkMarkdownRendered(markdown: _doc, directory: '.'),
      ),
    ));
    expect(tester.takeException(), isNull);
    for (final kind in ['comment', 'code', 'table']) {
      expect(find.byKey(Key('webwork-markdown-$kind-0')), findsOneWidget,
          reason: kind);
      expect(find.byKey(Key('webwork-markdown-$kind-1')), findsOneWidget,
          reason: kind);
    }
  });

  testWidgets('WONETESTA20-M2: <details><summary> reads as its label, the '
      'closing tag as nothing [1012]', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: WebworkMarkdownRendered(
          markdown: '<details><summary>📤 result (18 chars)</summary>\n\n'
              '```text\nThree beds.\n```\n\n</details>\n',
          directory: '.',
        ),
      ),
    ));
    expect(find.text('📤 result (18 chars)'), findsOneWidget);
    expect(find.textContaining('<details>'), findsNothing);
    expect(find.textContaining('</details>'), findsNothing);
    expect(find.textContaining('Three beds.', findRichText: true), findsWidgets);
  });
}
