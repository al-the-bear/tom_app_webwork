/// woneprpd118 — which sections a document has unsaved changes in.
///
/// D4 §4.5's close prompt lists the dirty sections, and [WebworkDocument.dirty]
/// is document-scoped, so the document keeps the list beside the flag: fed by
/// its own §8.2 events, reset with the flag.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = '00000000-0000-4000-8000-000000001181';
const idA = '00000000-0000-4000-8000-000000001182';
const idB = '00000000-0000-4000-8000-000000001183';

WebworkDocument doc() {
  final d = WebworkDocument(rootId: idRoot)
    ..attachSection(WebworkSection(
        id: idRoot, headline: 'Root', type: WebworkSectionType.container))
    ..attachSection(WebworkSection(
        id: idA, headline: 'A', type: WebworkSectionType.text))
    ..attachSection(WebworkSection(
        id: idB, headline: 'B', type: WebworkSectionType.text));
  d.markClean();
  return d;
}

void main() {
  group('WONEPRPD118 unsaved sections', () {
    test('WONEPRPD118-C1: a load names nothing, an edit names its section '
        '[0930]', () {
      final d = doc();
      expect(d.unsavedSectionIds, isEmpty,
          reason: 'adopting sections is loading, not user work');
      d.updateHeadline(idA, 'A2');
      expect(d.unsavedSectionIds, {idA});
      expect(d.dirty, isTrue);
    });

    test('WONEPRPD118-C2: markClean resets the list with the flag [0930]', () {
      final d = doc()..updateHeadline(idA, 'A2');
      d.markClean();
      expect(d.unsavedSectionIds, isEmpty);
      expect(d.dirty, isFalse);
    });

    test('WONEPRPD118-C3: a removed section stays listed by id [0930]', () {
      final d = doc()..deleteSection(idB);
      expect(d.unsavedSectionIds, contains(idB),
          reason: 'a deletion is unsaved work although the section is gone');
    });

    test('WONEPRPD118-C4: a preferences change dirties without naming a '
        'section [0930]', () {
      final d = doc();
      d.updatePreferences(
          WebworkPreferences.scriptingGroup, {'profile': 'full'});
      expect(d.dirty, isTrue);
      expect(d.unsavedSectionIds, isEmpty);
    });
  });
}
