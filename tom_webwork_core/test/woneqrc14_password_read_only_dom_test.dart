/// woneqrc14 — wave 1 ships the password type read-only (D10, woneqrc3 and
/// woneqrc14 amendments), so a script's `createSection(type: password)` is
/// refused in every document and under every profile, before a command is
/// applied: the document holds no new section and is not dirtied.
///
/// Core's own `WebworkDocument.createSection` is deliberately not refused —
/// stores, the merge and the later editing flow create through it.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const _idRoot = '00000000-0000-4000-8000-000000000001';

WebworkDocument _document() => WebworkDocument.of(rootId: _idRoot, sections: [
      WebworkSection(
        id: _idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
      ),
    ]);

void main() {
  for (final locator in ['notes.webwork', 'vault.webwork.kdbx']) {
    for (final allowSave in [false, true]) {
      test(
          'WONEQRC14-1: createSection(type: password) is refused in $locator '
          '(allowSave: $allowSave) and leaves the document unchanged', () {
        final document = _document();
        final before = document.sections.keys.toSet();
        final dom = WebworkDom(document, WebworkLocalDomSink(document),
            context: WebworkDomContext(locator: locator, allowSave: allowSave));

        expect(
          () => dom.currentDocument.createSection(
            id: '00000000-0000-4000-8000-0000000000aa',
            type: WebworkSectionType.password,
            headline: 'Bank',
            parentId: _idRoot,
          ),
          throwsA(isA<WebworkDomException>().having(
              (e) => e.message, 'message', contains('read-only'))),
        );
        expect(document.sections.keys.toSet(), before);
        expect(document.sections[_idRoot]!.children, isEmpty);
        expect(document.dirty, isFalse);
      });
    }
  }

  test('WONEQRC14-2: every other authorable type is still created by a script',
      () {
    final document = _document();
    final dom = WebworkDom(document, WebworkLocalDomSink(document),
        context: const WebworkDomContext(locator: 'vault.webwork.kdbx'));
    var n = 0;
    for (final type in WebworkSectionType.authorable) {
      if (webworkTypeWithholdsContent(type)) continue;
      n++;
      final id = '00000000-0000-4000-8000-0000000001${n.toString().padLeft(2, '0')}';
      dom.currentDocument.createSection(
          id: id, type: type, headline: type.name, parentId: _idRoot);
      expect(document.sections[id]!.type, type);
    }
    expect(n, greaterThan(5));
  });
}
