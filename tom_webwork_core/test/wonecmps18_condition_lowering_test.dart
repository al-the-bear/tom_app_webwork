/// wonecmps18 — the S6 seam: a condition is decided by `tom_core_query`'s one
/// evaluator, reached only through `WebworkMatchCondition.lower`; and the
/// index contract and the backlink index are `tom_core_query`'s, with
/// Webwork's instances built on them.
///
/// Exercised against the real tree, where it holds, and against synthetic
/// trees built to cross it, including the anti-vacuity branch.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/seams.dart';
import 'package:tom_core_query/tom_core_query.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../tool/package_seams.dart';

void main() {
  final webworkRoot = resolveWebworkRoot(Directory.current.path);
  final workspaceRoot = resolveWorkspaceRoot(webworkRoot);
  final scratch = Directory(p.join(workspaceRoot, 'ztmp', 'wonecmps18'));
  var counter = 0;

  String fixture(Map<String, String> files) {
    final root = p.join(scratch.path, 'seam${counter++}');
    final dir = Directory(root);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    for (final entry in files.entries) {
      final file = File(p.join(root, entry.key));
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(entry.value);
    }
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    return root;
  }

  const lowering = 'TomPropertyQuery lower() => TomPropertyQuery([]);\n';

  group('S6', () {
    test('WONECMPS18-S1: the real tree holds', () {
      expect(auditConditionLowering(webworkRoot), isEmpty);
    });

    test('WONECMPS18-S2: naming the types and sorting is the design', () {
      final root = fixture({
        'tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
        'tom_webwork_core/lib/src/model/board.dart': lowering,
        'tom_webwork_ui/pubspec.yaml': 'name: tom_webwork_ui\n',
        'tom_webwork_ui/lib/panel.dart':
            'bool f(TomPropertyQuery q) => q.terms.isEmpty;\n'
            'final s = TomPropertySorter<int>(value: (x, k) => x);\n'
            '// TomQueryTerm(...) in a comment is prose.\n',
      });
      expect(auditConditionLowering(root), isEmpty);
    });

    test('WONECMPS18-S3: a query built elsewhere, or a predicate of its own, '
        'is reported', () {
      final root = fixture({
        'tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
        'tom_webwork_core/lib/src/model/board.dart': lowering,
        'tom_webwork_ui/pubspec.yaml': 'name: tom_webwork_ui\n',
        'tom_webwork_ui/lib/panel.dart':
            "final q = TomPropertyQuery([TomQueryTerm('a', TomUnset())]);\n"
            'class Near implements TomPropertyPredicate {}\n',
      });
      final found = auditConditionLowering(root);
      expect(found.map((v) => v.seam).toSet(), {'S6'});
      final text = found.map((v) => v.message).join('\n');
      expect(text, contains('constructs TomPropertyQuery'));
      expect(text, contains('constructs TomQueryTerm'));
      expect(text, contains('declares Near'));
    });

    test('WONECMPS18-S4: a tree with no lowering fails rather than passing '
        'empty', () {
      final root = fixture({
        'tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
        'tom_webwork_core/lib/src/model/board.dart': 'class Board {}\n',
      });
      expect(
        auditConditionLowering(root).single.message,
        contains('confines nothing'),
      );
    });
  });

  group('the shared contract', () {
    const root = 'f0000000-0000-4000-8000-00000000000a';
    const note = 'f0000000-0000-4000-8000-000000000001';
    final t0 = DateTime.utc(2026, 10, 21);
    WebworkDocument document() => WebworkDocument(rootId: root)
      ..attachSection(
        WebworkSection(
          id: root,
          headline: 'Root',
          type: WebworkSectionType.container,
          created: t0,
          children: [WebworkChild(ref: WebworkRef.section(note))],
        ),
      )
      ..attachSection(
        WebworkSection(
          id: note,
          headline: 'Note',
          type: WebworkSectionType.text,
          created: t0,
          content: {'format': webworkDocFormat, 'blocks': []},
        ),
      );

    test('WONECMPS18-C1: the backlink index is the shared one, read through '
        "Webwork's ref source, and a condition reaches it lowered", () {
      final index = WebworkBacklinkIndex.build(documents: {'d': document()});
      expect(index, isA<TomBacklinkIndex<WebworkDocument>>());
      expect(index, isA<TomIndex<TomBackref>>());
      expect(index.refs, isA<WebworkRefSource>());
      expect(index.backrefsOf('d', note).single.sourceId, root);
      final containers = const WebworkMatchCondition(
        types: [WebworkSectionType.container],
      ).lower(today: t0);
      expect(containers, isA<TomPropertyQuery>());
      expect(index.query(containers).single.ownerId, root);
      final texts = const WebworkMatchCondition(
        types: [WebworkSectionType.text],
      ).lower(today: t0);
      expect(index.query(texts), isEmpty);
    });

    test('WONECMPS18-C2: an edge carries a WebworkIndexSource as its origin, '
        'and an event moves it', () {
      final doc = document();
      final index = WebworkBacklinkIndex.build(documents: {'d': doc});
      expect(index.entries.single.origin, WebworkIndexSource.section);
      var changed = false;
      doc.changes.listen((event) => changed |= index.applyEvent(event, doc));
      doc.removeChild(root, 0, label: 'Unlink');
      expect(changed, isTrue);
      expect(index.entries, isEmpty);
      expect(index.hasBackrefs('d', note), isFalse);
    });
  });
}
