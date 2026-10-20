/// woneprpc22 — the §5.2 extractor map seen from its **consumers**.
///
/// `woneprpc21` wrote the two missing extractors, made the map total and
/// asserted that totality (`WONEPRPC21-13`). What it asserted was the *map*.
/// This file asserts the two things that actually use it, because a registered
/// extractor a consumer bypasses is exactly as invisible as a missing one — and
/// the consumers are not alike: `WebworkSearch` runs it twice, once on the bulk
/// index and again on every §8.2 `contentChanged` event, while
/// `WebworkAiContextAssembler` runs it inside a walk of its own with a privacy
/// backstop wrapped round it.
///
/// The claim is behavioural throughout — "a term in a script's source finds the
/// section", not "the assembled string equals this" — because how context is
/// *framed* is D13 §3's business and is being re-pointed at the §7 visitor
/// under `woneprpd25`. A test that pinned the framing would have to be deleted
/// by that work rather than survive it.
library;

import 'dart:async';

import 'package:test/test.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = 'c2200000-0000-4000-8000-000000000001';
const idScript = 'c2200000-0000-4000-8000-000000000002';
const idDataset = 'c2200000-0000-4000-8000-000000000003';
const idPassword = 'c2200000-0000-4000-8000-000000000004';
const locator = '/docs/handbook.webwork';

WebworkSection scriptSection() => WebworkSection(
      id: idScript,
      headline: 'Nightly rebuild',
      type: WebworkSectionType.script,
      content: const {
        'language': 'dart',
        'source': 'void main() {\n  dom.sections.where(isStale).forEach(touch);\n}',
      },
    );

WebworkSection datasetSection() => WebworkSection(
      id: idDataset,
      headline: 'Clients',
      type: WebworkSectionType.dataset,
      content: const {
        'schema': [
          {'name': 'name', 'type': 'text'},
          {'name': 'tier', 'type': 'select'},
        ],
        'records': [
          {'id': '00000000-0000-4000-8000-0000000000e1', 'name': 'Acme', 'tier': 'gold'},
        ],
      },
    );

WebworkSection passwordSection() => WebworkSection(
      id: idPassword,
      headline: 'Deploy login',
      type: WebworkSectionType.password,
      content: {
        'username': 'admin',
        'password': TomProtectedValue.of('hunter2'),
        'url': 'https://example.com',
      },
    );

WebworkDocument buildDoc() {
  final document = WebworkDocument(rootId: idRoot);
  document
    ..attachSection(WebworkSection(
      id: idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      children: const [
        WebworkChild(ref: WebworkRef(sectionId: idScript)),
        WebworkChild(ref: WebworkRef(sectionId: idDataset)),
        WebworkChild(ref: WebworkRef(sectionId: idPassword)),
      ],
    ))
    ..attachSection(scriptSection())
    ..attachSection(datasetSection())
    ..attachSection(passwordSection());
  return document;
}

WebworkSearch indexed() =>
    WebworkSearch()..addDocument(locator, buildDoc());

List<String> hits(WebworkSearch search, String text) => [
      for (final entry in search.query(WebworkSearchQuery(text: text)))
        entry.sectionId,
    ];

void main() {
  group('D2 §5 search reaches all nine types', () {
    test(
        'WONEPRPC22-1: a script is found by a term in its source, not only by '
        'its headline [0918]', () {
      final search = indexed();
      // The whole point of the type (D33): the source *is* the content. A
      // headline-only hit would pass a naive test while leaving the body
      // unreachable, so the term is deliberately one the headline does not
      // contain.
      expect(hits(search, 'isStale'), [idScript]);
      expect(hits(search, 'forEach'), [idScript]);
      expect(search.entries.firstWhere((e) => e.sectionId == idScript).headline,
          isNot(contains('isStale')));
    });

    test(
        'WONEPRPC22-2: a dataset is found by a cell value and by a column name '
        '[0918]', () {
      final search = indexed();
      expect(hits(search, 'Acme'), [idDataset]);
      expect(hits(search, 'gold'), [idDataset]);
      // A property name is as findable a thing as a value; dropping the header
      // would make a dataset's columns the one part of a document nothing
      // indexes.
      expect(hits(search, 'tier'), [idDataset]);
    });

    test(
        'WONEPRPC22-3: the password exclusion is unchanged — Title yes, fields '
        'never [0918]', () {
      final search = indexed();
      expect(hits(search, 'Deploy'), [idPassword]);
      for (final secret in ['hunter2', 'admin', 'example.com']) {
        expect(hits(search, secret), isEmpty, reason: '§5.2: secrets never '
            'enter the index');
      }
      expect(
        search.entries.firstWhere((e) => e.sectionId == idPassword).text,
        isEmpty,
      );
    });

    test(
        'WONEPRPC22-4: the incremental path extracts too — an edited script is '
        'findable by its new source [0918]', () async {
      // A different code path from `addDocument`: the §8.2 `contentChanged`
      // route re-runs the extractor for one section. An extractor registered
      // for the bulk index only would pass every assertion above and leave a
      // typing user unable to find what they just wrote.
      final document = buildDoc();
      final search = WebworkSearch();
      final subscription = search.follow(locator, document);
      addTearDown(subscription.cancel);

      expect(hits(search, 'reticulate'), isEmpty);
      document.updateContent(idScript, const {
        'language': 'dart',
        'source': 'void main() => reticulate(splines);',
      });
      await Future<void>.delayed(Duration.zero);

      expect(hits(search, 'reticulate'), [idScript]);
      // And the superseded source is gone, not merely shadowed.
      expect(hits(search, 'isStale'), isEmpty);
    });

    test(
        'WONEPRPC22-5: an override map can replace an extractor but cannot '
        'remove one [0918]', () {
      // Totality is structural for the consumers, not just asserted of the
      // default map: both spread the defaults and then the overrides, so a
      // caller-supplied partial map narrows nothing.
      final search = WebworkSearch(extractors: {
        WebworkSectionType.text: (section) => 'REPLACED',
      })
        ..addDocument(locator, buildDoc());
      expect(hits(search, 'isStale'), [idScript]);
      expect(hits(search, 'Acme'), [idDataset]);
    });
  });

  group('D13 §3 context assembly reaches all nine types', () {
    String contextFor() =>
        const WebworkAiContextAssembler().assemble(buildDoc(), idRoot).text;

    test(
        'WONEPRPC22-6: a script\'s source reaches the model\'s context [0918]',
        () {
      // The half of this gap that is not a search bug: a user asking the
      // assistant about code sitting in the document was getting an answer
      // assembled without it.
      final context = contextFor();
      expect(context, contains('isStale'));
      expect(context, contains('Nightly rebuild'));
    });

    test('WONEPRPC22-7: a dataset\'s cells reach it too [0918]', () {
      final context = contextFor();
      expect(context, contains('Acme'));
      expect(context, contains('gold'));
    });

    test(
        'WONEPRPC22-8: and the password rule is untouched by either addition '
        '[0918]', () {
      final context = contextFor();
      expect(context, contains('Deploy login'));
      for (final secret in ['hunter2', 'admin', 'example.com']) {
        expect(context, isNot(contains(secret)));
      }
    });

    test(
        'WONEPRPC22-9: there is no extractor map here to remove one from '
        '[0918]', () {
      // The assembler holds no per-type table of its own: what reaches a
      // model is the §7 projection, whose registry is total by its own guard.
      // So a type cannot be dropped from the context without being dropped
      // from print and copy, where it would be seen.
      final context = contextFor();
      expect(context, contains('isStale'));
      expect(context, contains('Acme'));
      expect(context, contains('```dart'),
          reason: 'a script reaches the model as §7 renders it');
    });
  });

  group('the two registries stay total together', () {
    test(
        'WONEPRPC22-10: §5.2 extraction and §7 projection agree on which types '
        'exist [0918]', () {
      // Each is asserted total on its own — woneprpb7 for projections,
      // WONEPRPC21-13 for extractors. What this adds is that they are total
      // over the *same* set: the failure both guards exist for is a later spec
      // adding a type to the enum, and a type added to one registry only would
      // satisfy both assertions while being invisible to exactly one of search
      // and print.
      expect(
        webworkDefaultSectionTextExtractors().keys.toSet(),
        webworkDefaultSectionProjections().keys.toSet(),
      );
      expect(
        webworkDefaultSectionTextExtractors().keys.toSet(),
        WebworkSectionType.values.toSet(),
      );
    });
  });
}
