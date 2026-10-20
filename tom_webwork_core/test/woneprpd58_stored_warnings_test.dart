/// WONEPRPD58 — a bundle that had to leave sections out says so when it is
/// read, and goes on saying so after it is saved again.
library;

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = 'd5800000-0000-4000-8000-000000000001';
const idNotes = 'd5800000-0000-4000-8000-000000000002';
const idBank = 'd5800000-0000-4000-8000-000000000003';

WebworkDocument withPassword() {
  final d = WebworkDocument(rootId: idRoot);
  d.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Root',
    type: WebworkSectionType.container,
    children: [
      WebworkChild(ref: WebworkRef(sectionId: idNotes)),
      WebworkChild(ref: WebworkRef(sectionId: idBank)),
    ],
  ));
  d.attachSection(WebworkSection(
    id: idNotes,
    headline: 'Notes',
    type: WebworkSectionType.text,
    content: {'text': 'plain'},
  ));
  d.attachSection(WebworkSection(
    id: idBank,
    headline: 'Bank',
    type: WebworkSectionType.password,
  ));
  return d;
}

void main() {
  const store = WebworkBundleStore();
  final t0 = DateTime.utc(2026, 9, 29, 9);

  test(
      'WONEPRPD58-1: a stripped bundle, reopened, carries what it left out '
      '[0929]', () async {
    final medium = TomMemoryBundleMedium();
    final saved = await store.save(withPassword(), medium, now: t0);
    expect(saved.warnings, hasLength(1));

    final reopened = await store.load(medium);
    expect(reopened.sections.containsKey(idBank), isFalse);
    expect(reopened.root.children, hasLength(1),
        reason: 'the reference went with the section, so the tree looks '
            'complete — which is why the list is needed');
    expect(reopened.storedWarnings, saved.warnings);
    expect(webworkStrippedHeadline(reopened.storedWarnings.single), 'Bank');
  });

  test('WONEPRPD58-2: a bundle that left nothing out carries nothing [0929]',
      () async {
    final medium = TomMemoryBundleMedium();
    final plain = withPassword()..detachSection(idBank);
    await store.save(plain, medium, now: t0);
    expect((await store.load(medium)).storedWarnings, isEmpty);
    expect(WebworkDocument(rootId: idRoot).storedWarnings, isEmpty);
  });

  test(
      'WONEPRPD58-3: saving the reopened bundle again does not erase the '
      'record [0929]', () async {
    final medium = TomMemoryBundleMedium();
    await store.save(withPassword(), medium, now: t0);

    final reopened = await store.load(medium);
    reopened.updateHeadline(idNotes, 'Notes, edited');
    final again = await store.save(reopened, medium,
        now: t0.add(const Duration(minutes: 1)));
    expect(again.warnings, isEmpty,
        reason: 'this save stripped nothing, and its result says so');

    final third = await store.load(medium);
    expect(third.storedWarnings, hasLength(1),
        reason: 'the bundle is still missing the section');
    expect(webworkStrippedHeadline(third.storedWarnings.single), 'Bank');
  });

  test('WONEPRPD58-4: the same strip twice is recorded once [0929]', () async {
    final medium = TomMemoryBundleMedium();
    await store.save(withPassword(), medium, now: t0);
    await store.save(withPassword(), medium,
        now: t0.add(const Duration(minutes: 1)));
    expect((await store.load(medium)).storedWarnings, hasLength(1));
  });

  test('WONEPRPD58-5: a warning of another kind names no headline [0929]', () {
    expect(webworkStrippedHeadline('something else happened'), isNull);
  });
}
