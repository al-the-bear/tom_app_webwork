/// woneprpd85 — two writers on one folder's queue cannot lose each other's
/// entries, and an entry's identity does not depend on who assigned it.
///
/// Measured first (D85-01, against the file-per-queue journal): two
/// `WebworkMediumAnnotationJournal` instances over one medium, appending at
/// the same time, each read the empty file, each numbered its entry 1, and
/// the second write replaced the first — one of the two mutations was gone
/// from the only record of it. Not a duplicate number: a lost write.
///
/// The journal is now a **directory of one file per entry**, keyed by a
/// minted key (`<queuedAt µs>-<instance>-<counter>`) — an append is one
/// atomic write, so no writer reads-modifies-writes over another; `pending`
/// lists the directory oldest-first; `complete` deletes one file.
library;

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idTasks = 'd8500000-0000-4000-8000-000000000001';

Future<WebworkAnnotationJournalEntry> add(
  WebworkAnnotationJournal journal,
  String id,
) => journal.append(
  sectionId: idTasks,
  kind: WebworkAnnotationKind.comment,
  change: WebworkAnnotationChangeKind.added,
  id: id,
  payload: {'id': id, 'body': 'from $id'},
);

void main() {
  late TomMemoryBundleMedium medium;
  late WebworkMediumAnnotationJournal a;
  late WebworkMediumAnnotationJournal b;

  setUp(() {
    medium = TomMemoryBundleMedium();
    a = WebworkMediumAnnotationJournal(medium: medium);
    b = WebworkMediumAnnotationJournal(medium: medium);
  });

  test('D85-01: two writers appending at once both keep their entry [0930]',
      () async {
    await Future.wait([add(a, 'mine'), add(b, 'theirs')]);

    final pending = await a.pending();
    expect(pending.map((e) => e.id).toSet(), {'mine', 'theirs'},
        reason: 'the measured failure: one of the two was overwritten');
    expect(await b.pending(), hasLength(2), reason: 'both see both');
  });

  test('D85-02: keys are minted, distinct across writers, and order by time '
      '[0930]', () async {
    var t = DateTime.utc(2026, 9, 30, 12);
    DateTime clock() => t;
    final a = WebworkMediumAnnotationJournal(medium: medium, clock: clock);
    final b = WebworkMediumAnnotationJournal(medium: medium, clock: clock);
    final first = await add(a, 'first');
    t = t.add(const Duration(microseconds: 1));
    final second = await add(b, 'second');
    t = t.add(const Duration(microseconds: 1));
    final third = await add(a, 'third');

    expect({first.key, second.key, third.key}, hasLength(3));
    expect((await b.pending()).map((e) => e.id), ['first', 'second', 'third'],
        reason: 'oldest first across writers');
    // The key names the file, so a second process finds the same entry.
    expect(await medium.exists('${a.path}/${second.key}.yaml'), isTrue);
  });

  test('D85-03: completing one writer\'s entry leaves the other\'s [0930]',
      () async {
    final results = await Future.wait([add(a, 'mine'), add(b, 'theirs')]);
    await a.complete(results[0].key);
    expect((await b.pending()).single.id, 'theirs');
    await b.complete(results[1].key);
    expect(await a.pending(), isEmpty);
    expect(await medium.listFiles(), isEmpty,
        reason: 'a drained queue leaves no file behind');
  });

  test('D85-04: two entries of one writer in one microsecond keep their '
      'order [0930]', () async {
    final t = DateTime.utc(2026, 9, 30, 12);
    final one = WebworkMediumAnnotationJournal(medium: medium, clock: () => t);
    await add(one, 'add');
    await one.append(
      sectionId: idTasks,
      kind: WebworkAnnotationKind.comment,
      change: WebworkAnnotationChangeKind.removed,
      id: 'add',
    );
    expect((await one.pending()).map((e) => e.change.name), ['added', 'removed'],
        reason: 'remove(id) after add(id) must stay in that order');
  });

  test('D85-05: the memory journal mints the same shape of key [0930]',
      () async {
    final journal = WebworkMemoryAnnotationJournal();
    final x = await add(journal, 'x');
    final y = await add(journal, 'y');
    expect(x.key, isNot(y.key));
    expect(x.key, matches(RegExp(r'^\d{16}-[0-9a-f]{8}-[0-9a-f]{8}$')));
    await journal.complete(x.key);
    expect((await journal.pending()).single.id, 'y');
  });
}
