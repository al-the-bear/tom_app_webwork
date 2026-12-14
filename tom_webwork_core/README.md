# tom_webwork_core

Core document model of **Webwork** — a universal, hierarchical, multi-type
document format ("second brain") — with **dual serialization** over one model:

- **Plaintext YAML bundle** — one YAML file per section
  (`<headline-slug>--<short-id>.webwork.yaml`), a `webwork.yaml` root manifest,
  and per-section history under `.history/<uuid>/<timestamp>.webwork.yaml`.
  Backed by a directory (`mydoc.webwork/`) or a ZIP archive
  (`mydoc.webwork.zip`).
- **KDBX container** (`mydoc.webwork.kdbx`, AuthPass on-disk format) — one KDBX
  entry per section (entry UUID = section UUID), native entry history plus a
  recycle-bin move for a removed section, encryption at rest, native password
  sections (KDBX-only; stripped with a listed warning when exporting to a
  plaintext bundle), and per-file keys via `TomKdbxKeyProvider`.

**Merging is one contract, not one per format.** `webworkMergeDocuments` (D1 §8.3) is
the only document merge: both serializations read into the shared model,
classify per section UUID against the common ancestor, and write the result
back. The kdbx-native `KdbxFile.merge` is deliberately unused — it is two-way
(so a deletion can outrank an edit, which §8.3 rule 3 forbids), it settles
genuine disagreements silently (no conflict record, no merge view), and it
reconciles *entries*, so document-scoped meta custom-data does not merge at all.
`MergeContext` is therefore not re-exported from `tom_webwork_kdbx.dart`. What
each mode contributes is *retention* of the losing version: `.history/` in mode
a, entry history (or the recycle bin, for a deletion) in mode b.

**The merge itself is `tom_core_sync`'s.** `webworkMergeDocuments` hands the
three section maps to `tomMergeKeyed` through `WebworkSectionRecordCodec` — a
section's UUID, its `modified` stamp and its canonical fragment — and settles
only what is document-scoped itself: preferences and carried records taken
whole from the winning manifest, assets as the union. The D11 §7.2 annotation
merge is the same function with two options set (an edit against a deletion is
reported; a tie goes to the later canonical text). Conflicts are
`TomMergeConflict<WebworkSection>`, §8.4 records `TomConflictRecord<WebworkSection>`,
and both stores keep history through `tom_core_sync`'s history port — the
bundle through `TomMediumHistoryStore`, the KDBX container through
`tom_kdbx_store`'s `TomKdbxHistoryStore`, both at `tomHistoryDepth`.

**Only two divergent edits surface.** Of the six per-UUID classes (D28 §5),
five settle silently: unchanged, taken from one side, the same change on both,
and **a deletion on one side against an edit on the other**
(`keepModifiedOverDelete`) — the edit stands, and since a deletion has no state
to retain there is no loser for `.history/`, no §8.4 record and nothing a
three-way view could compare, so the merge returns no conflict and the sync
engine never moves the document to `conflicted`. A conflict, a §8.4 record and
the D5 §5 view are for two edits that disagree, settled to the newer `modified`
(ours on a tie) with the loser retained. `webworkSectionConflict` still
accepts a missing side, for a caller outside the merge that holds such a triple.

Only copies of one document merge (§8.3 rule 4): inputs whose root sections
differ, or whose `formatVersion`s have different majors, are refused with
`TomMergeRefusedException` before any section is compared. The store's
save-time re-merge and the sync unit's pull pass the refusal on — a save fails
with it, a sync cycle reports it as its error — and the working copy is left
as it was.

**A merge edits the open document; it does not replace it** (D2 §7, §8.2).
`webworkMergeDocuments` computes the result as a value. `webworkMergeInto` — what the store's
lost-race re-merge and the sync unit's pull call — applies that result to the
document somebody has open, through the mutation API, as **one** composite
group (`webworkMergeLabel`) whose every event has origin `merge`. The
`WebworkOpenDocument.document` is final: editors, the shell's undo history and
every index stay bound to the one object, each hears exactly the sections that
changed, and one Undo restores the document as it was before the merge. A pull
into a document that held no unsaved work leaves it clean, since it then holds
nothing the container does not.

**A newer major format is refused, never misread** (D1 §10).
`WebworkFormatVersion` parses `"<major>.<minor>"` for both stores. A bundle
manifest or KDBX meta declaring a newer major than
`WebworkDocument.currentFormatVersion` is refused on load — and on a save over
it — with `WebworkVersionException`, whose message names both versions and the
container's locator; a newer minor loads, and an older major is migrated on
load (see "What a load and a save check" below). Every save writes
`WebworkDocument.currentFormatVersion`, whatever version the document was read
in. A bundle save whose sections would share one file name (§5.2) fails with
`WebworkNameCollisionException`, naming both section ids, before it writes
anything.

Section references use the unified `[<document-locator>]#<section-uuid>`
format, byte-identical across all three container formats — and so is a
section's serialized fragment, which is what lets the same document move
between modes without rewriting anything.

The package also carries the cross-cutting services that must not depend on
Flutter or on a content package: categories, search, TOC, the appointment /
todo / collaboration models and their codecs, the iCalendar codec, the D3 §4
commit journal, the D28 sync engine over the `TomStorage` CAS port, and the
settings container.

The todo model is the shared one, `TomItem` from the published
`tom_todo_model` (which reaches no file system), so a C3 item, a
collaboration todo, a todo file and Worktracker read and write one model. It
carries every field of the workspace todo schema (D8 §2.2): beside the nine
shared fields `scope` (`TomTodoScope`), `decisions` (`TomTodoDecision`),
`references` (`TomTodoReference`, held in `links.external`), `blocked_by`,
`blocked_until`, `notes`, the authors, the dates and the orchestration fields
(held in `workflow`). Its field set is closed
and equal to the schema's, which the workspace script `_bin/check_todo_model.py`
checks in both directions; `tomApplyDecisionRule` is the schema's rule that an
open decision means `decision-needed`. Core keeps what is Webwork's: the C3
body codec (`WebworkTodoCodec`), the index and the board. `recordCreation(on:, author:)` stamps `created` and `author`
on a new todo, and `changeStatus(next, on:, by:)` moves it to another status
while keeping the completion facts true — entering `completed` records
`completed_date` and `completed_by`, leaving it clears both, `updated` is
stamped. Every editing surface uses the two, with the author id from
`TomIdentity.attributionOf`, which reads the `unknown` sentinel as no
author.

Todos move and copy between a C3 section, a C4 board and a todo file as a
`WebworkTodoTransfer` (D36 §10). A transfer holds:

- the todos, whole, since the field sets are one;
- where they came from (`WebworkTodoTransferSource`);
- whether the transfer is a move;
- for a move, the links (`webworkTodoTransferLinks`) and board pins
  (`webworkTodoTransferPins`) it leaves pointing across;
- for a drag, how to take the todos out of the source once the target is
  written.

`webworkTodosIntoSection` is a section's id rule: a move keeps an id that is
free, and a copy or a collision gets a fresh one. Every landed todo carries a
reference back (`webworkTodoTransferReference`). The plain-text clipboard
flavour is `webworkTodoTransferText`, a YAML list in the workspace schema, and
`webworkParseTodoTransferText` reads one back (a todo file's `todos:` too).
`webworkInsertTodosIntoSection` and `webworkRemoveTodosFromSection` are one
write each, so a move is one undo entry on each side.

The two cross-cutting **indexes** are here for the same reason — a type's
model, codec and index live in core while only its Flutter-bearing editor lives
in the type package. `WebworkTodoIndex` aggregates C3 section items and
anchored todos; `WebworkEventIndex` aggregates §5.3 calendar bodies and §6.1
sidecar appointments and expands recurrences live (§4.2). The consumers that
settle the question have no widget tree: the D9 §6.2 iCalendar export is driven
from `tom_webwork_ui`, which may not name a content-type package, and the
D19/D20 planners are plain Dart.

Both — and D26's `WebworkBacklinkIndex` — are **instances of one contract**,
`TomIndex<T>` from `tom_query` (seam S5): `entries`
is what an index holds, each a `TomIndexEntry<T>` carrying its payload, its
id, the section it belongs to (`ownerId`) and whether it came from a body or
from the collaboration file (`origin`, a `WebworkIndexSource`); `query` takes
the D8 §5.2 `match:` condition lowered — `index.query(condition.lower(today:
today))` — and is implemented once, in `TomIndexQuery`, over `valueOf`; `valueOf(entry, key)` is the property lookup
and answers null for an unset property and for a key the instance does not
carry, `properties` saying which keys it does. `build` is a factory on each
instance. A consumer written against the contract reads either index, which
is what lets the dataset index that replaces them be swapped in under the call
sites. The package audit fails on a class named as an index that is not an
instance, and names the three instances D2 §6a lists: one that leaves the
contract or disappears fails by name. `type` and `category` are answered from
the entry's section; `category` is the **effective** set, also for a section no
document holds, which resolves as its own root.

**No instance answers for a password section** (D25 §11, seam S9): not a
payload property, not a section facet. `WebworkIndexSections.answersFor` asks
`webworkWithholdsPasswordContent`, every instance consults it before it
answers, and `WebworkIndexSections.valueOf` answers null for one — an index is
a projection, and a `match:` over it would otherwise read a value back one
predicate at a time.

Both offer their contents as export
components (`toICalEvents`, `toICalTodos`), each carrying the section it
belongs to or is anchored on.

`WebworkICalImportPlan` is the other direction, in two steps: `compute` says
what an import would do and `apply` does it. An `X-WEBWORK-SECTION` anchor is
honoured — the component goes into the named section's body when that section
can hold it, and to the annotation store, anchored on that section, when it
cannot — and an anchor that cannot be honoured is in the plan's warnings
before anything is written. `apply` records the document writes and the
annotation writes as one history entry.

**The calendar model is `tom_calendar_model`'s.** The appointment
(`CalendarAppointment`), the recurrence subset, the occurrence and form
transforms, the time frames and clock, times in words, tasks and the RFC 5545
codec (`ICalendarCodec`) are that package's. What is core's is the §5.3 body
codec (`WebworkCalendarCodec`), the event index, the import plan, and
`WebworkICalendarCodec` — Webwork's dialect over the shared codec: its
`PRODID`, `X-WEBWORK` for the extension properties, and a D8 todo mapped onto a
`CalendarTask` and back on the §6.3 priority bands.

**An import never aborts (D9 §6.2).** `WebworkICalendarCodec.decode` skips a
component the model cannot hold — a timed `DTEND`, `DURATION` or `EXDATE` on
an all-day event — and lists it as `skippedComponent`; the rest of the file is
imported. An all-day `DURATION` takes the same exclusive→inclusive step as
`DTEND`, so `P1D` is one day. A **`RECURRENCE-ID` override** is imported the
§4.4 way rather than read as a second copy of its series: its occurrence joins
the series' `EXDATE`, and the override becomes a standalone appointment whose
id is a v5 UUID of the series `UID` and the occurrence (fresh, and the same on
a re-import). The report names it as `detachedOccurrence`. When the series is
not in the file, the plan adds the `EXDATE` to the series the target calendar
holds, and reports the override when no such series exists. The series is
never replaced. A `TZID=` or floating time taken as UTC is reported (`assumedUtc`) once per
component — the `UID` with its `RECURRENCE-ID` — so an override, being an
appointment of its own, reports its own. The real-provider fixtures under
`test/fixtures/provider_ics/` (Radicale, Nextcloud, Google, Calendar.app) hold
the codec to what services actually write; `tool/provider_ics/scrub_ics.py`
turns a real export into one. Google Tasks has no iCalendar form, so its
field vocabulary is a JSON capture under `test/fixtures/provider_json/`, with
the D16 §4.2 `google-tasks` mapping asserted against it.

**The recurrence subset is exact (D9 §4.1).** `CalendarRecurrenceRule.tryParse`
accepts the parts in the combinations §4.1 names and refuses everything
else — a repeated part, `COUNT` with `UNTIL`, a timed `UNTIL` without `Z`,
`BYDAY`/`BYMONTHDAY` on `DAILY` or `YEARLY`, `BYMONTHDAY` on `WEEKLY`, and on
`MONTHLY` anything but one ordinal weekday or one day of the month. One
`BYMONTH` exception: Calendar.app's yearly rule, `FREQ=YEARLY;BYMONTH=<m>;
BYMONTHDAY=<d>`, is accepted when the month and day are the start's — the
caller passes the start (`tryParse(rule, start:)`), and the rule parses to
plain `FREQ=YEARLY`, so an Apple birthday recurs every year. The appointment
re-reads its rule when its start moves. A refused
rule is kept verbatim and the series shows its base occurrence (§4.3), which is
what the editor's custom-recurrence badge announces.

**A calendar prints its occurrences (D9 §8.2).** `WebworkCalendarCodec.project`
lists one `<when> — <title> (<location>)` line per occurrence inside the print
window, date-ordered across appointments, with the description as an indented
paragraph and the rule in words (`calendarDescribeRecurrence`) under a series'
first printed occurrence. The window is the document's, not a screen's: every
base occurrence plus every occurrence of a bounded series (capped at
`WebworkCalendarCodec.maxPrintedOccurrences`, with a "… and N more" line); an
unbounded series prints its first occurrence and its rule. `<when>` has no
device frame, so a printout is the same on every machine.

`WebworkEventIndex` answers the same question in two frames, and the split is
D9 §3's: `eventsOn` partitions by **UTC** day, which is right for storage, and
`eventsOnDayIn(date, frame)` by the day a user is looking at (§3.2), read in
the frame given, which is what a calendar grid needs — an event at 23:00 in
UTC+8 is stored on the previous UTC day. All-day events are exempt (§3.3) and
are matched against their date in both. The §4.2 expander is untouched and
stays UTC-only; the framed query computes the UTC window the day occupies in
its frame and asks the expander about that. `CalendarClock` pairs a "now" with
the frame an editor reads days in: `CalendarClock.system` is the device's clock
and zone, and `CalendarClock.fixed` stops it at an instant and an offset.

**How an appointment's time is said** is one function, `calendarDescribeTimes`
(D9 §3.5): UTC always; the wall clock of the place it was created in,
when the appointment's `createdIn` offset records one; and the device's, when
the caller is a screen and passes its frame. The D5 §7 projection passes none,
so print, copy, a published site and an agent tool write the same text on
every machine. `createdIn` travels as `X-WEBWORK-CREATED-IN` in iCalendar.

**A calendar day has a frame.** An instant has no day of its own, so every
editing transform that turns one into a day takes a `CalendarTimeFrame` —
`CalendarAppointmentEditing.setAllDay`, `CalendarOccurrenceEdit.replaceSeries` —
and defaults to `CalendarTimeFrame.utc`, which is what keeps a caller with no
user in front of it deterministic. An editor passes `CalendarTimeFrame.device`;
a test passes `CalendarTimeFrame.fixed(offset)`. `CalendarRecurrenceEditing.shiftDays`
converts the days a rule names between the UTC days it is stored in and the
days a frame reads.

**Structural operations (D5 §1–§5)** are functions over the D2 mutation API,
each one undo group and each refusing before it writes anything. Which D2
calls each one is, D5 §9's table, is asserted against what each records
(`WONEQR45-2m`):

- `webworkExtractSelection` performs the whole D5 §2 matrix. A selection is
  one of six shapes (`WebworkBlockRange`, `WebworkCellRange`,
  `WebworkItemSelection`, `WebworkAppointmentSelection`, `WebworkChildRange`,
  `WebworkLineRange`), and `webworkExtractionTargets` is the matrix itself —
  exhaustive over the section types, so a type added later has to be given a
  row. An unlisted pair raises `WebworkExtractionRefused` with its reason;
  `webworkPromoteTodoItems` (D8 §3.4) is the todo row. A selection that holds
  an embedded section is refused with the units named — an embed block in a
  text range, an embed marker in a script range, a **section cell** in a sheet
  range — since an embedded section is already a part (§1.2).
- `webworkInlineEmbedded` is the inverse: extract-then-inline returns the body
  it started from. A part of another type is converted by the same matrix,
  read from the part's side, except where inlining would destroy what
  extraction only sets aside — a sheet's formulas, or a script's source.
  `webworkReferenceSites` answers who else references a part, which is the
  sharing question a caller asks first.
- `webworkInsertReference` adds a reference to a section that already exists
  and refuses one that would make a section embed itself, naming the cycle
  (`webworkReferenceCycle`). Every refusal is typed
  (`WebworkReferenceRefused.kind`): a password host, a target on another
  storage backend (D3 §2.2), one that does not resolve, a cycle, or an
  occupied sheet cell.
- `webworkResolveSectionConflict` writes a D5 §5 resolution into the open
  document: the chosen version through `updateType` / `updateHeadline` /
  `updateCategories` / `updateContent` / `updatePresentation` /
  `updateTemplate` / `setChildren` — the section keeps its identity, and a
  field that already agrees writes nothing — a chosen deletion through
  `deleteSection`, and the §8.4 record's retirement last, in the same group.
  The written version takes the resolution's moment as its `modified`: a
  resolution is an edit. `webworkSectionConflict` makes a conflict from
  any `(base, ours, theirs)` a caller holds, choosing the winner as the merge
  does (seam S13).

**Annotations follow the content** (D5 §1.1, §3.1). `webworkFollowExtraction`
moves every annotation anchored on a moved unit into the bucket of the
section the unit went to: a unit whose id survived keeps its anchor, a sheet
cell moves by the range offset (top-left onto A1), a unit converted under a
new id anchors on the new section as a whole; a reply goes where its thread
root goes, and section-level annotations stay with the host.
`webworkFollowInline` is the inverse when the inline deleted the part —
everything on it, appointments included, comes to the host. Each move is an
add and a remove through `WebworkAnnotationEdit`, returned for the caller to
record in the same `WebworkUndoStack.group` as the operation, so one undo
returns block and comment. A store write that fails stops the follow and is
returned (`WebworkAnnotationFollow.error`), never thrown: the operation
stands, a half-made move is taken back, and the rest stay where they were.
`webworkAnnotationFollowNotice` is its D3 §7 finding.

Every extraction leaves an **embedded child slot**. A host whose body is
positional also marks the place in the body — a `webwork_embed` block in a
text body, a section cell in a sheet, a `// webwork:embed` marker in a script
— and `webworkOutgoingRefs` lists every reference a section holds, wherever it
holds it. The serialize visitor expands an embed once, where the body places
it.

A calendar target refuses a selection containing an undated unit and names it
(D5 §2 rule 1): `CalendarAppointment` requires `start` and `end`, so the
extraction neither invents a date nor extracts only the dated half.

Moving sheet cells needs formulas that can be **read and written back**, so
the formula grammar of `tom_formula` carries D7 §2.2's `$` markers and §2.3's cross-section
references (`='#<uuid>'!B2`), `formulaSource` prints an AST as source,
and `rewriteFormulaReferences` moves references by rewriting nodes rather than
text. A reference into another sheet evaluates through
`webworkSheetEngine`; a cycle across sheets is a cycle of cells.

Copy, paste and fill (D7 §2.2, §5.4) are the other consumer of the `$`
markers, in `formula/sheet_clipboard.dart`. `webworkShiftFormula` moves every
relative row and column by the offset and keeps every `$` part — where a
structural rewrite keeps *every* reference on its cell — and a reference
shifted off the sheet is `#REF!`. `webworkCopySheetCells` takes a rectangle's
sources plus a plain-text flavor of its computed values (a section cell's
text, a range as the projection's table); `webworkPasteSheetCells` writes
them shifted, a section cell as another transclusion with the embedded slot
it needs, rebasing locators into another document and refusing — before any
write — a section that would make the sheet embed itself;
`webworkSheetClipFromText` reads text copied elsewhere as typed entries.
`webworkFillSheetCells`, `webworkClearSheetCells` (a section cell loses its
`$ref`, the section and its slot stay), `webworkSetSheetRowHeight` and
`webworkSetSheetColumnWidth` complete the set; each write is one undo group.
`WebworkSheet.heightOf` is D7 §6's row height: the override, else 4× base for
a row holding a section cell, else base.

`webworkSpliceScript` is D33 §6.3: a script's source with the script sections
extracted out of it put back in place, and a line map from every spliced line
to the section it was written in. Extraction therefore does not change what a
script does. It splices to the depth a frame draws (D5 §6): the sections a
run's markers name are depth 1, depth 8 is spliced and a marker that would
reach depth 9 refuses the run (`webworkSpliceDepthLimit`).
`webworkScriptEmbedMismatches` says where a script's markers and its child
slots disagree — a marker no slot carries, an embedded slot no marker places —
so the body can draw each as the D5 §3.3 placeholder; neither is removed.

`WebworkBoardsOverview` also carries the **workspace-level calendar view**
(D9 §5): *"the calendar editor of a calendar section shows that section's own
appointments; the workspace-level calendar view shows the full index."* The two
scopes are deliberately different, and the section editor's narrowness is a
rule rather than an omission — D8 §9.3 is where the wide one lands, since
`tom_webwork_ui`'s `WebworkActivityArea` is closed and Boards is the panel §9 gives the
cross-cutting views to. A recurring appointment appears there **once**, as its
series: expansion is a grid's business, and a list that expanded would be
unbounded for a rule with no `COUNT`.

`WebworkBoardsOverview` (D8 §9) is **not** a third one, and the distinction is
seam S5's: it aggregates nothing of its own. The todo half is
`WebworkTodoIndex` built per document; the §5.2 filtering is that grammar's own
evaluator (S6). What it adds is the fact a *document-scoped* index cannot carry
— which document a row opens from — and the two decisions that follow:
attribution by containment, so a folder store serving two open documents claims
each anchored todo once, and a **count** rather than a list for annotations on
sections no open document holds, since their only action is the one thing they
cannot do.

One of those indexes is also a **write path**, not just an aggregation.
`WebworkTodoIndex` (D8 §3.3) knows which store each todo came from, so it is
where a write belongs: a caller changes a todo by id and the index routes it —
a C3 section item back into its section body, an anchored todo through
`WebworkAnnotationStore` — returning a `WebworkTodoEdit` whose variant carries
the right inverse for that origin. The index itself stays derived, and **converges from the §8.2
stream**: a write never patches an entry, and `applyEvent` folds an event in by
re-reading the section the event names — the event says *which* section changed
and nothing about what it now holds, so the section stays the authority. Both
halves are cached (parsed C3 bodies, and the anchored bucket list) so that the
index has one freshness rule rather than two; `refreshAnnotations` re-reads the
anchored half wholesale, which is the right granularity when there is nothing
to parse. `rebuild()` remains the **un-followed** path, for an index nobody is
feeding events to.

`WebworkEventIndex` (D9 §5) converges the same way and differs in one
documented place: its projection is **sorted**, so the materialised list is
memoised where the todo index's is not — `eventsOn` is asked once per day cell,
so a month grid wants it ~35 times in a frame. What the two share is
`webworkSectionIndexTarget`, which answers *which* events matter and *where to
look*: ask D2 §8.2's partition rather than testing `sectionId == null` (a
`conflictsChanged` event is document-scoped **and** names a section), skip
`childrenChanged` (items and appointments live in `content`), and let the
document rather than the mutation say what the section now holds.

**The change kinds.** `WebworkDocument.changes` emits one of these, and
`WebworkChangeEvent.isSectionScoped` answers the Scope column:

<!-- change-kinds -->
| Kind | Scope | `sectionId` |
| ---- | ----- | ----------- |
| `added` | section | the new section |
| `removed` | section | the removed section |
| `contentChanged` | section | the section |
| `metaChanged` | section | the section |
| `childrenChanged` | section | the parent |
| `preferencesChanged` | document | **null** |
| `conflictsChanged` | document | the anchor section |
<!-- /change-kinds -->

The table is checked against events the mutation API emits
(`test/woneprpc92_change_vocabulary_test.dart`), so a kind added without a row
fails there.

It **computes no inverse of its own**. A section write goes through the type's
codec into `webworkWriteContent`, which routes to the owning document's §2.3
`updateContent` — so the inverse, the `modified` bump, the dirty flag, the §8.2
event and the recorder entry are all the API's, produced once where the write
happens. The index passes that inverse on, and passes on **null** the same way:
`apply` returns `WebworkTodoEdit?`, because "nothing changed" is an answer the
API already gives and synthesising an edit to avoid it would hand a caller an
undo entry for a write nobody made.

The collaboration route carries the same guard, and there it is not tidiness. A
D11 envelope's `updated` stamp is what §7.2 reconciles on, so rewriting an
unchanged todo would move the device ahead of a remote edit it never saw — a
merge won by touching something and changing nothing — and the store's change
event would cost a D28 sync cycle for a write with no content.

`webworkSectionPlainText` sits beside the search extractors and shares them: it
projects a section — or one **block** of it, addressed by the content type's own
block id — as plain text, for surfaces that quote rather than search (the D11
§8.1 annotation panel is the first). It is here rather than in a UI package
because reading raw format-defined `content` maps (D1 §7) is the only way to
project *every* type from somewhere that cannot depend on the content-type
packages. It is also what makes the D10 §7 rule structural rather than a UI
convention: a password section has no text extractor, so this yields `''` no
matter what is asked of it. An unresolvable block id likewise yields `''` — not
the whole section, which would quote text the user never selected.

**A mutation made while a sync unit owns the container is kept** (D11
§7.1.1). The store writes nothing while a unit owns its container, so a
mutation used to be in memory until the unit's next push, and a process that
ended between two ticks lost it. `WebworkAnnotationStoreBase.pendingJournal`
is where it is kept: every mutator appends the operation, with its payload,
before it returns; the unit's push completes the entries the bytes it
committed carried, and no others; `load` replays what the queue holds onto
the state it read and marks those sections as waiting, keeping the state as
read for the unit's first merge to classify against. A store that writes its
own container appends nothing. The queue is a **directory of the folder's
own**, distinct from the Issues backend's §7.3 queue
(`WebworkAnnotationQueue.unpushed`), holding one file per entry named by a
key the appending journal mints (`<queuedAt µs>-<instance>-<counter>`): the
queue has more than one writer by construction, and a one-file queue numbered
`max(existing) + 1` was measured losing one of two concurrent appends outright
(woneprpd85). An append writes one new file and reads nothing; `pending()`
lists the directory oldest-first; `complete(key)` deletes one file.

**A flush is serialised, never shared.** Two `flush()` calls in flight both
snapshotted the same dirty set and each persisted it — a wasted re-encode on
the sidecar, two concurrent reconciles of one issue on the Issues backend. A
waiter now follows the flush in flight and then flushes what is dirty *then*:
each dirty section is written once, a section dirtied meanwhile is written by
the next flush rather than dropped (sharing the first result would drop it,
which is the opposite of `load()`'s shared walk and why that fix does not
transfer), and a waiter behind a failed flush tries at once with the sections
the failure left dirty, receiving its own verdict (woneprpd88).

The D11 §5 backend switch has its two primitives here, because both are
transports-and-model work rather than UI: `webworkMigrateAnnotations` copies one store
into another and returns a report **per section and kind**
(`WebworkAnnotationMigrationReport.bySection`, one entry for every section the
copy carried, including one whose items were all already in the target; the
totals are sums over it), naming what it **skipped** because the target
already held it — so re-running an interrupted migration is safe — and
`WebworkAnnotationStoreBase.retireSource()` makes the source
undiscoverable. Retirement is defined as an **observable**, not a mechanism,
because the three media share nothing: after it, a *freshly constructed* store
on the same folder loads **zero buckets**, and no annotation content was
destroyed. Both sidecar forms snapshot the container into
`.history/collaboration/<stamp>.retired.webwork.{yaml,kdbx}` — the KDBX one as
the container's bytes, so its per-bucket history survives — and then delete
the live file, so §4.1 discovery no longer finds it; the issue store
neutralises each body marker and drops the family + section labels — per issue
through the public `retireIssue`, which the scale suite also uses to cap its
corpus (woneprpd91). No content is destroyed — §5 asks an operator to verify a
report, and a verification whose only outcome is irreversible is not a
verification. An un-retired source is simply **inert**, since a folder's
backend comes from the §5 pin rather than from §4.1 discovery.
`webworkRetireMigrationSource` takes the section ids the folder's **open**
documents hold and refuses a retirement out of GitHub Issues that carried any
other section (`WebworkMigrationExtentRefused`, naming the count): an Issues
store holds every annotated section of its repository, so retiring it would
retire another folder's annotations too (D11 §5, woneqr24 item 7).
`webworkCheckRetirementExtent` is the one check, shared with the retirement
of a source a probe found left behind.

A comment's `id` is a UUID, checked on read: `WebworkComment.fromMap` refuses
any other shape (and lower-cases the id), so a sidecar or KDBX bucket holding
one is refused whole; on the Issues backend a marker naming a non-UUID id is
refused as a marker and the comment is read as an unmarked one. An edit keeps
`author` and records the editor in `editedBy`, on a comment and on a todo
envelope alike (`WebworkComment.editedAt`,
`WebworkAnnotationEnvelope.editedAt`); the Issues backend carries it in the
comment marker, percent-encoded (D11 §1.2, §8.1 rule 7).
The Issues store also **reports** the one fact it holds that nothing else can
see: a marker enumeration (D11 §6.1.1) that could not complete logs one
`annotation.marker-index.incomplete` finding at `warn` through the D3 §7 port
the composition root binds — the repository, the counts, and the **cause**
(`incomplete-results`, `behind-witness`, `page-ceiling`), because the three
have three remedies and the last changes the cost law for good. A complete
enumeration logs nothing; the fallback it reports on was correct and silent.
Its reconcile's thread read is **conditional** (`If-None-Match`, D11 §6.1.1):
the request is still spent — woneprpc72 showed it cannot be skipped — but a
`304` costs no quota and carries no body, and it witnesses the thread itself
where the issue's `updated_at` could not. The tag and the cached thread live
per section, apart from the merge ancestor, and are dropped by the store's own
comment writes; a thread past one page is not tagged.

## Serialize / flatten (D5 §7–§8)

`WebworkSerializeVisitor` is the **one** thing in Webwork that turns a section
subtree into a single formatted stream. Copy-with-formatting, print, PDF/HTML
export and the D23 office backends all consume it; none of them walks the tree
itself, because none of them is handed a tree — they are handed the visitor's
sealed block list, and the plain-text (Markdown-structured) and HTML flavors are
**emitters over that list**, not second walks.

The visitor owns the traversal, the §6 heading/indent rebasing, the §8 tree cut
(subtree vs this-page) and the assembly. It owns **no per-type formatting at
all**: how a todo line, a sheet row or a fenced script region looks belongs to
the type, next to the type, bound through a registry that is total over the
section types. So adding a section type adds a projection beside that type and
changes nothing here — and print output cannot drift from clipboard output,
because there is only one rendering of each.

That negative claim is enforced rather than documented:
`test/woneprpb7_serialize_visitor_test.dart` asserts line-for-line equality
against each type's own projection, substitutes a sentinel projection to prove
there is no second path, and guards the visitor's **source text** against any
mention of `WebworkSectionType` — so a `switch (section.type)` fails the suite.

**The IR carries inline runs, not just block structure.** §7 says "text → rich
text verbatim"; it was verbatim in structure only, because the projection
concatenated each block's delta runs into one string and the formatting was gone
before the IR existed. `WebworkInlineSpan` carries the D6 §2.3 attribute set —
closed by seam S20, with unknown attributes preserved verbatim — and one nesting
order serves both flavors, so the HTML and the Markdown cannot disagree about
which mark wraps which. Code is innermost and nothing goes inside it; underline
and colours have no CommonMark spelling, so the plain flavor renders their text
unmarked rather than emitting HTML into the flavor whose purpose is not to be
HTML.

The reason this cost the other eight content types nothing is one property:
**`text` is still the plain concatenation and `spans` defaults to empty.** A
projection that hands over a string gets one unstyled run, and the §5.2
extractors, the D11 quote projection and the woneprpb7 equality assertions see
exactly what they always saw.

**Adjacent identical runs merge in one place** (seam S20).
`webworkMergeAdjacentRuns` is the one merge: the projection uses it for its
spans (`webworkMergeSpans`), and the write path uses it for the stored delta
(`webworkNormalizeDelta`, via `webworkNormalizeTextBlocks`, which the editor
package's codec applies to every body it writes). The stored form compares a
run's attributes whole, unknown ones included, so normalizing never loses or
invents one; a non-text insert is kept and never merged across.

**An embed has no children** (D6 §3.1). Nesting comes from the referenced
section's own content: the projection does not walk nodes stored under a
`webwork_embed` block, `webworkBodyRefs` does not read them, and
`webworkNormalizeTextBlocks` drops them on write. A `ref` that is missing or
not a §4.1 reference projects as a marker naming what was stored
(`webworkEmbedRef`, `webworkInvalidEmbedLabel`) — never an exception.

**An embed contributes its headline only** to the D6 §5 plain-text projection
and to search: `plainTextLines` / `textLines` take a `resolve` callback, and an
embed whose reference resolves contributes the section's headline as one line.
The search extractor resolves through the section's own document, so a body is
found under its own section and not a second time under every host. The §7
visitor still expands an embed in place for print, export and the clipboard.
The TOC is section headlines only; heading blocks in a body never reach it.

**Deleting an embed deletes its slot** (D6 §3.3). `webworkWriteTextBody` writes
a text body and, in the same undo group, removes one `embedded` child slot per
`webwork_embed` block the write took out — only the reference; the section
stays. It is the editor package's write path.

**Where an embedded section expands is the D5 §1.1 placement rule**, and the
visitor takes it from `webworkUnplacedEmbeds` — the function the frame asks —
so a print and the page put each embed in one place. A body that marks the
place of a reference projects an unexpanded `WebworkEmbedBlock` there and the
visitor expands it there: a text body at its `webwork_embed` block; a sheet at
its **section cell**, in the one form a table allows — the cell shows the
reference label, `↳` and a space, and the section's headline (the reference as written when
it does not resolve), and the section follows **immediately after the table**,
before anything else of the host, in row-major cell order (D7 §7); a script at
its `// webwork:embed` **marker**, which splits the fence — the code before is
one region, the section stands where the line stood, the code after is the next
region (D33 §7); a region a first- or last-line marker leaves empty is not
emitted, and the marker's indentation is code, not list depth. Only the slots no
body places — all of a checklist's, a calendar's, a container's or a board's —
expand after the body, in slot order, less any the body drew as a placeholder:
a script's marker with no slot is the D5 §3.3 placeholder at its line and is
never resolved (the slot is the authority), and its slot with no marker is the
placeholder after the source (`webworkScriptUnmatchedMarkerLabel`,
`webworkScriptUnmarkedSlotLabel`, the sentences the script body draws). The
emitters change nothing for any of this: the stream already carries two code
regions and an embed between them. Cycles, the depth-8 limit, a withheld
document and an unresolved reference are decided in the one `_expand`, so a
section cell's cycle is the same `[cycle: …]` marker a text embed's is.

A **table** carries runs per cell on the same terms. `WebworkTableBlock(rows)`
takes a grid of strings and stays `const`, which is what the sheet and dataset
projections build — their cells are values. `WebworkTableBlock.rich(cells)`
takes a grid of runs, which is what a D6 §2.2 `table` block projects to, so a
bold word or a link in a cell reaches both flavors. `rows` is always the words
and `runsAt(row, column)` always the runs, one unstyled run for a plain cell.

A Markdown table row is one line and a `|` ends a cell, so the plain-text flavor
makes every cell safe to sit in one, whichever projection built the table
(`WebworkPlainTextEmitter` escapes each cell privately): a pipe is written `\|`, including inside
a code span or a link target, and a line break becomes a space. The HTML flavor
renders the pipe as it is and the break as `<br>`.

**A cross-document reference resolves through a port, not a map.** §7 requires
the visitor to be pure and synchronous *and* calls for lazy ref resolution;
those fit together only if loading happens outside the walk. The map that used
to carry it asked the caller for the transitive closure of the ref graph before
the walk that computes it — a question nobody can answer, whose wrong answer
produced a rendering that looked finished with a marker where content should
have been. `WebworkDocumentResolver` asks one synchronous question instead, and
the run **reports what it reached for** (`unloadedDocuments`), so a caller
converges on the closure by rendering, loading what was named, and rendering
again — no second walk. "Not loaded" and "not there" stay distinct: the first is
fixable by loading something and is recorded, the second is a broken reference
that stays broken and is not, because retrying it would loop forever.

**The port is base-aware.** A reference records its document relative to the
document that holds it (`../handbook.webwork#<uuid>`, format spec §4.1), and a
resolver keys documents by the locator each is loaded under — so a locator as
written is not a key. The port answers both directions (`documentAt` for a key,
`locatorOf` for the base), and every walk resolves through
`WebworkDocument.resolveRef`, which joins the reference to its **holder's**
locator with `webworkAbsoluteLocator` (`resolver.documentFrom(holder, …)`). As
a walk crosses into another document the holder changes with it: the serialize
visitor, the TOC, the script splice and a cross-document sheet's formulas all
read a referenced section's own references from that section's document, so a
nested `#<uuid>` and `appendix/x.webwork` mean what they mean *there*. The
locator recorded in `unloadedDocuments` is the joined one — exactly what the
next pass will look up. A holder the resolver cannot place has no base, and its
locators are taken as written.

**A reference stays on one storage backend** (D3 §2.2). A locator's backend is
its scheme — `github`, `mem`, or the local filesystem for a path
(`webworkLocatorBackend`) — and a reference whose locator, joined to its
holder's, names another backend than the holder's
(`webworkCrossBackendReference`) is refused at every authoring path
(`webworkCheckReferenceBackend`: insert-reference, the section picker, a
script's DOM insert, whose sinks carry the run's document locator) and never
resolves on load, whatever is open. Another GitHub repository is the same
backend. `WebworkReferenceResolution.unresolvedFrom` says why any reference
does not resolve — `crossBackend`, `notLoaded`, `missingSection` or
`unreadablePart` (the section is bound to a part that could not be read,
D33 §2.5, with the `WebworkPartLoadError` attached) — and is what the
serialize visitor's markers and warnings, and the shell's frame and Explorer,
render from. A crossing is not reported in `unloadedDocuments`:
loading cannot resolve it.

**Totality is not enough on its own**, which is the one thing that registry
taught. The `dataset` entry was registered, total and returned an empty block
list, so the assertion passed while a dataset section printed as nothing — the
exact silent outcome totality exists to prevent, with the guard satisfied. A
projection that has something to report now has somewhere to report it:
`WebworkProjectionContext` carries a `warn` sink wired to the same `warnings`
list the visitor's own exclusions use, so a §8 flow has one list to surface. It
defaults to a const no-op rather than being nullable, for the reason
`TomNullDiagnostics` does.

The dataset projection is what that sink is for, and the line it reports across
is **stored vs computed** — D25 §3.1's own line, not a wave boundary. A body
carrying `records` holds its whole table in the section and prints without an
index; `formula`/`rollup` columns are **omitted and named in a warning** rather
than shown blank, because a declared column with empty cells reads as "no
values", which is false; and a §2.3 section-backed dataset renders a marker,
because an empty table would assert "no rows" about a dataset that has them.

A record's id is a UUID (D25 §2.2): a row without one is refused by the reader
into `refusedRecords`, left out of the table with a warning, and preserved in
the body on save. `WebworkDocument.resolveRecordRef` resolves a `#<uuid>`
naming a stored record to a `WebworkRecordRef` — the dataset section and the
record — beside `resolveRef`, which stays the section path every walk takes and
answers null for a record id. Saved view descriptors read as
`WebworkDatasetView` (`id, name, renderer, filter, sort, groupBy`, unknown keys
kept in `extra`); wave 1 reads and writes them and does nothing else with one.
The codec writes a dataset body in D25 §10.2's order — schema in listed order
with each definition's keys in `WebworkDatasetProperty.keyOrder`, records and
views **by `id`** — through the same ordering functions the models' `toMap`
use, so the two cannot write different bytes for one body.

The §5.2 **search extractors** carry the same totality guard for the same
reason. D2 §5.2's table predated D25 and D33, so `dataset` and `script` were
absent from the map and indexed as the empty string — indistinguishable from a
body with no text. Contributing nothing stays a legitimate answer (`container`,
`password`); it is now spelled `_extractNone` rather than omitted. The D2 §4.1
**anchor** path gained the dataset too: a record's id is minted in the one UUID
space (D25 §2.2), so a D11 annotation quotes `#<section>!<record>` exactly as it
quotes a checklist row — through the same codec the §7 table uses, so a quote
and a printed row show the same cells in the same order.

The map has **one consumer**, `WebworkSearch`, which runs it twice — once on
the bulk index and again on every §8.2 `contentChanged` event, so an extractor
registered for one path only would leave a typing user unable to find what
they just wrote. It spreads the defaults before any caller-supplied overrides,
so a partial override map narrows nothing.

**What a model is given is not this map.** `WebworkAiContextAssembler` (D13 §3)
holds no walk and no per-type table: its text is the D5 §7 rendering, through
`webworkRenderContext`, the third entrance to the one walk beside
`webworkRenderPrint` and `webworkRenderClipboard`. So a model is told what a
reader is shown — a sheet's computed values rather than its formula sources, a
task's status, priority and due date rather than its bare title, a script as a
fenced region — where search indexes what a search is for. The assembler adds
what only a context needs: a budget, under which whole sections are dropped
from the end of the walk and named, and the D13 §4 check that a password
section's page is its title and nothing else — a check that runs in every
build over every page, including pages reached through a `$ref` into another
document (each page carries the section it renders), and throws
`WebworkAiPasswordContextError`, never an `assert` a release build would
strip. A reference that does not resolve, and a cycle, are marker
lines: a model is told that something is not there. The `context` target
differs from the others in one place only — a password section reached by the
walk contributes its title, which D13 §4 permits, where print and copy leave it
out.

**A document that opted out of AI contributes nothing** (D13 §4.2 rule 2,
§5.5). `WebworkWithholdingResolver` wraps any resolver and withholds the
documents its `admits` predicate refuses; to a projection or a formula such a
document is simply not loaded, and the visitor renders a reference into it as
nothing at all — no page, no marker — listing the section it left out in
`excludedSectionIds`. Every other resolver withholds nothing, so print and copy
keep their markers. The assembler reports both kinds of absence in
`WebworkAiContextMetadata`: `elidedSectionIds` (dropped for the budget) and
`excludedSectionIds` (withheld), and a focus whose own document is withheld
assembles to no text with the focus excluded. `webworkAiRequest` — the one
place an integration point builds a request — puts the assembled text in the
model's system channel and `webworkAiElisionNote` after it, the one sentence
that tells the model what the context leaves out, by section id only, since an
excluded section's headline is content too. The metadata also lists
`includedSectionIds`, the sections whose pages the text carries, and the
request summarises all of it for the trail as `tom_llm`'s
`LlmContextSummary`: the ids included, counts of what was elided and excluded,
the length — never the text.

**The provider port is `tom_llm`'s.** A provider is an `LlmProvider`, a
request an `LlmRequest`, and a run a stream of the `LlmEvent` union — the same
contract the brain's providers and the Agent SDK provider in
`tom_core_agentic` implement, so Webwork declares no provider interface of its
own. What Webwork adds is what a request is *for*: `WebworkAiTask`, which
`webworkAiRequest` carries as the request's purpose (the prompt's role), so the
provider and the session registry route on it without naming Webwork. The
instruction is the user channel; the model and session the request names are
its options; a request that draws on an encrypted document keeps its trail in
memory. `AgentToolBinding` is an `LlmToolBinding` — the declarations
and the call a tool-capable provider relays — and `WebworkBundleTrailMedium` and
`webworkTrailLog` give `tom_llm`'s trail file writer Webwork's storage
medium and its D3 §7 log.

The run events, the sessions, the trails, the trail view's fold and the trail
files are `tom_llm`'s too, documented in its README: `LlmTrails` keeps
every session's records on the main isolate, `llmSessionFor` puts the agent
run in `chat` and every other purpose in `default`, `LlmSessionRegistry` holds
the sessions a user makes (stored under the device key `aiSessions`),
`llmTrailEntries` folds records into what the trail view shows, and
`LlmTrailFileWriter` keeps one `live-trail.<session>.md` per session in the VS
Code extension's format, with a quest session's history entries in its quest
folder. Every completed run carries the `LlmCallReport` it is attributed by,
kept from the run's own events by an `LlmRunAccount`.

This is also why the **sheet model and the formula engine live here** rather
than in `tom_webwork_spreadsheets`: §7 requires a sheet to project computed
values, not formulas, and the visitor runs headless in export backends, print
jobs and D35 agent tools, none of which can reach an evaluator parked behind a
Flutter widget package.

## Which section types have an anchorable unit (D2 §4.1)

`webworkSectionHasBlock` is the predicate an editor asks before reporting a
block selection, and it is **exhaustive over `WebworkSectionType`**, so a new
type has to be decided rather than defaulted. Five types have a unit — a
`text` block, a `spreadsheet` cell, a `todo` item, a `calendar` appointment of
the section's own, a `dataset` record. Four have none, each for a reason
stated on the predicate: `kanban` (a card is another section's todo, anchored
there by D8 §5.4), `script` (one block scalar), `container` (its units are
sections) and `password` (D10 §7). `webworkSectionPlainText(blockId:)`
resolves through the same lookups, so the two cannot disagree. A `dataset`
record is a unit by **membership** — one whose cells are all empty still
anchors. It is also the D2 §4.2 orphan check: the annotation panel asks it,
and there is no second resolver. An annotation outlives its section — neither a
store nor `webworkMergeAnnotations` drops an item whose section or block is
gone; it is shown degraded.
`test/woneprpd81_anchorable_units_test.dart` holds the table.

## Where "beside" lands, and which rule covers a folder

`WebworkDocument.slotOf` answers "which parent holds this section, at which
index" by walking the tree **in reading order** from the root — the path the
D4 §6.2 breadcrumb shows — and falls back to a scan only for a section no path
reaches. A tab carries no path (D4 §2.2), so a section referenced from two
places is always acted on at its first occurrence, and every "insert beside"
agrees with the breadcrumb.

Where ancestry matters, a place in the tree is a `WebworkTreePath`: a start
section and the `(parent, index)` hops below it (D2 §2.2). A path names
**slots**, not sections, so a section held by two parents — or by one parent
twice — has a path per slot. The TOC gives each entry one
(`WebworkTocEntry.path`), and `WebworkCategoryResolver.effectiveForPath`
resolves effective categories along one, refusing a hop that names no slot or
does not start where the path is with an `ArgumentError`.

`tomLongestLocationPrefix` / `tomLocationCovers` is the one rule by
which a setting keyed by storage location applies to a folder: the longest
covering location wins, matched on a path boundary (a rule on `…/team` does not
reach `…/teammates`). Both location-keyed groups use it — `collaboration`
(D11 §4.2, §5) and the D13 §4.2 folder layer `WebworkAiSettings.folderEnabled`,
which `webworkAiSwitchFor` resolves between the global switch and the
document's own opt-out, narrowing only.

## One write path (D2 §2.3 and §7)

A section's fields are private. Every change goes through the document's
mutation API, which returns a `WebworkMutation` — the **inverse** of what it
just did — and publishes the change on the D2 §8.2 stream. That is not the
recommended way to write; it is the only one. `WebworkSection`'s setters are an
`@internal` "apply hand" that exactly two files may name (`model/section.dart`,
which declares them, and `model/document.dart`, which decides whether a write
routes through the owning document), and `content` / `children` / `sections` are
handed out as unmodifiable views. A section also knows its document and may be
adopted by exactly one, which is what makes "one write path" also mean "one
stream per section" — the cost being that an orphan section is not editable.

`WebworkMutation` is a **sealed** family (`WebworkSectionEdit`,
`WebworkChildrenEdit`, `WebworkSectionAdded`, `WebworkSectionRemoved`,
`WebworkPreferencesEdit`, `WebworkConflictEdit`, `WebworkMutationGroup`),
because a deletion cannot be expressed as "this section, before" — and because
sealing makes a new operation a compile-time hole in every consumer rather than
a silently unhandled case. `WebworkConflictEdit` is the inverse of a change to a
section's D1 §8.4 conflict record: `recordConflict` and `resolveConflict` are
§2.3 writes like any other, so resolving a conflict is undone together with the
section write it confirmed. A write that changes nothing returns `null`: it emits no event
and records no history, since an undo entry that undoes nothing costs a keypress
to discover, and §8.3 reconciles on `modified`, so a stamp bumped by a no-op is
a merge outcome changed by a no-op.

`WebworkUndoStack` (D2 §7) is a thin adapter over `tom_forge_core`'s
`DefaultUndoManager` — real reuse, reached through the narrow
`package:tom_forge_core/tom_forge_undo.dart` entry point so that the Forge
barrel's `dart:io` library stays out of this package's web-linkable default
barrel; the stack underneath is `tom_undo`'s `TomUndoStack`.
**Redo is derived rather than stored**: `captureInverses` collects what applying
a mutation inverts, so the captured group *is* the redo, and undo and redo are
literally the same closure. A group that spans an `await`
(`WebworkDocument.runGroupAsync`) collects the writes made in its own context
and no others, so a script run and a gesture in one document are two entries;
a callback registered outside the body joins it by running in its zone.
`group(label, body)` makes everything a body
records **one** entry — the document's inverses and any annotation edits
together, since a document group cannot hold a collaboration write. The history is per document and lives as long as the
model; a merge is an entry in it rather than a reason to drop it. Its depth is a **Webwork** number
rather than the manager's default — `webworkUndoHistoryDepth`, 1000, measured
through the real C1 editor, where `appflowy_editor` does not coalesce keystrokes
so ten characters are ten entries and the inherited 100 was about one sentence
of typing. **Dirty is measured against the saved state** (Forge's history
contract): the stack notes the position each save landed at — at the next step,
from the document's `saveCount`, or as the entry that made the save when a Save
as records itself afterwards — and when an undo or redo returns there the
document is level with what is stored again (`markAtStoredState`, which counts
no save). A saved state an edit discarded from the redo future is not returned
to. Past the bound the oldest entry is dropped silently, because every
further write drops another and a notice would be permanently on.

**A script creates no password section.** Wave 1 ships the password type
read-only (D10, woneqrc14 amendment), so the DOM's `createSection` refuses
`type: password` with a `WebworkDomException` in every document and under every
profile, before a command exists — the worker's replica and the owner's
document never hold it. Core's own `WebworkDocument.createSection` is not
refused: stores, the merge and the later editing flow create through it.

**A section created with no content gets its type's starting body**
(`webworkNewSectionContent`): a board its three status columns — *To do*,
*In progress*, *Done* (`webworkDefaultBoard`, D8 §6) — so it shows the todos
it reaches at once, and every other type an empty body. The columns are part
of the create's one undo entry.

**An operation is whole or not at all.** `createSection`, `deleteSection` and a
cross-parent `moveChild` each run as one `runGroup`, so a step that throws — a
parent that does not exist — rolls the others back and records nothing, and a
synchronous group's rollback also restores `dirty` and `unsavedSectionIds`.
The root cannot be deleted or detached, `attachSection` refuses an id the
document already holds, and `webworkIntegrateReferences` plans every copy
against the host before it writes any, keeping a section the host already holds
rather than copying over it (D2 §2.3: every mutation leaves a document that
serializes).

**Construction is not a write.** `WebworkDocument.of(rootId:, sections:)` builds
a document from sections — a new document, a scratch document, a test fixture —
before anything subscribes to it, so nothing is emitted, dirtied or recorded.
After that every change goes through the §2.3 operations. The writes that
record nothing — `adoptSection`, `adoptConflicts`, `adoptPreferences` and
`adoptPartLoadError` (the stores' load path), `restoreSectionFields`,
`restoreChildren` and `restorePreferenceGroup` (the bodies of an undo) and
`applyMerged` (the merge applied to the open document) — are `@internal` and
named, per member, only in the files that are their one legitimate caller.
`adoptSection` refuses an id the document already holds.

**Misuse is a program error, not a format one** (D2 §8.3). A call naming a
section the document does not hold, an id it already holds, the root as a
deletion target, or a preference group this build does not know throws
`ArgumentError` (an index out of range, `RangeError`); a call the document's
state refuses — closing a group that is not open — throws `StateError`.
`WebworkFormatException` is reserved for what is wrong with a container.

The seam is audited as **source text** — `tool/package_seams.dart` scans every
`tom_webwork_*` package's `lib`, `test`, `tool` and `example` for the apply-hand
names, and for any reference — a call or a tear-off — to one of the
non-recording writes outside its allowed files; it also requires
`WebworkOpenDocument.document` to stay final. One test file is allowed the
restore path: core's `test/support/section_fixtures.dart`, which restates a
section with a pinned `modified` stamp, because a merge fixture describes a
document as another device stored it and no mutation lets a caller choose the
stamp. A pubspec or package-graph check cannot express "these identifiers, from
these files only".

It has a second half, which is the same property seen from the other end: no
`lib/` file outside `mutation.dart` and `document.dart` may **construct** a
`WebworkMutation`. An inverse minted anywhere else describes a write the §2.3
API never performed, and the API is the only place that has the information at
the moment it is true. `WebworkTodoIndex` did exactly that until `woneprpc19` —
it synthesised a capture for its no-op branch purely to satisfy a non-null
return type — and the fix is the rule: a call that changed nothing returns
`null` and passes that on, rather than inventing an edge to fill the type.

The two halves scope **oppositely**, which is not an oversight. The setter ban
covers `test/` as well, because a test that sets a field by hand is precisely a
test that would keep passing after the mutation API stopped emitting. The
inverse ban does not, because a test that builds a mutation is testing the
mutation type — which is what `woneprpb4` legitimately does.

Its companion (S8-R) guards the other end of the same property: S8 makes the
document the only thing that *writes*, and S8-R makes its recorder the only
thing that *keeps* what a write reversed. No `tom_webwork_*` type outside this
package's `model/` may declare a callback handing a `WebworkMutation` out. Six
editors did until `woneprpc8`, no production host ever bound one, and the defect
that arrangement concealed was invisible from the outside: the board's two-body
drop assembled a group nobody could see while its two writes reached the undo
stack as two separate entries. A gesture spanning two writes needs a **group on
the document** (`runGroupAsync`), which is the only form the stack can observe.

**How much history a collaboration file keeps (D11 §2.1, §2.2).** The
plaintext sidecar keeps the file as a session found it, once, and any version
another writer left; it does not keep a copy per write. It keeps the newest
`tomHistoryDepth` of those, and never removes a retirement snapshot, which
is named `<stamp>.retired.webwork.yaml` (`….retired.webwork.kdbx` for the
encrypted form). The encrypted container keeps each bucket's newest
`tomHistoryDepth` versions, recycled buckets included.

`tool/check_package_seams.dart` is the command that runs the audit; it reports
**forty-three** boundaries. They are one list, `seamAudits` in
`tool/package_seams.dart`, which the command hands to the engine's
`runSeamAudits` and `auditAllSeams` iterates. The rules are Webwork's; the
engine they are written in — import and package graphs, entry-point rules,
source reading, the runner — is `package:tom_build_base/seams.dart`.
`test/woneqr58_conformance_audits_test.dart` reads that list from the
source and fails on any audit no test calls — so an audit cannot again run only
when somebody runs the command. **UTIL-HOME** keeps the shared utilities in one place: what Webwork takes from `package:tom_basics/utilities.dart` — the cancellation token, the SHA-256 helpers, the slug, the text codec, glob and gitignore matching, the YAML emitters — is declared in no `tom_webwork_*` library, bare or with the `Webwork` prefix, and the names are read from `tom_basics` itself, so a utility added there is covered the day it lands; the same holds for the shared stores, sync, settings, `tom_llm`, the `AgentSdk` names of `tom_core_agentic`'s `agent_sdk.dart`, the `Agent` names of its `agent_tools.dart` and the query names of `tom_query`; a Webwork type that extends or implements the shared type it is named after (`WebworkBacklinkIndex extends TomBacklinkIndex`) is an instance of it, not a copy. **CAL-HOME** keeps the calendar model in `tom_calendar_model`: the appointment, the recurrence subset, the occurrence transforms, the time frames, times in words, tasks and the RFC 5545 codec are declared in no `tom_webwork_*` library — bare, `Webwork`-prefixed, or with `Webwork` in place of `Calendar` — and the names are read from the package; a type that names the shared one it is called after builds on it, which is how `WebworkICalendarCodec` is Webwork's dialect over `ICalendarCodec`. **FILES-HOME** keeps the file system in one place: the file-system contract and its implementations are `tom_file_system`'s, and the editing session, the tree filter and the `.env` codec `tom_file_session`'s; they are declared in no `tom_webwork_*` library — bare, with `Webwork` in place of `Forge`, or under a name Webwork's own copy had — and the names are read from the two packages. **EDITORS-HOME** keeps the file editors in `tom_file_editors`: the text, `.env`, YAML and Markdown editors, the host interface they reach the application through, the source editor and the schema cache are declared in no `tom_webwork_*` library, bare or with `Webwork` in place of `Tom`; Webwork's host and its rich Markdown editing implement the shared interfaces, which is the design. **UI-HOME** keeps the notice queue and the golden harness in `tom_ui_support` and `tom_ui_testing`: `tomShowNotice` and the harness's fonts, comparator, known-red skipping and content, contrast, path and text-fit checks are declared in no `tom_webwork_*` library **or test**, bare or with `Webwork` in place of `Tom`, since the harness used to live in a test tree. **TOOLING-HOME** keeps the CI framework and the seam engine in `tom_build_base` (`ci.dart`, `seams.dart`) and the unreferenced-export audit in `tom_build_kit`: no `tom_webwork_*` library, tool or test declares one of their names again — bare, with `Webwork` in front, or under the name Webwork's own copy had (`parseWebworkTestCounts`, `workspaceImportClosureOf`, …); the names are read with the engine's own declaration scanner. **D4RT-HOST-HOME** keeps the resident script worker in `tom_d4rt_host` and the output transcript in `tom_basics`: the worker and its host, the interpreter pool, the parsed-program cache and output capture, and `TomOutputLine`, `TomOutputStream` and `TomOutputTranscript`, are declared in no `tom_webwork_*` library or test — bare, with `Webwork` in front, with `Webwork` in place of `D4rt`, or under the name Webwork's own copy had; and **ARC5-R4** counts `tom_d4rt_host` as an interpreter package, since it depends on `tom_d4rt`, so only `tom_webwork_scripts` may declare it. **TESTSUPPORT-HOME** keeps the shared test support beside what it supports: the roots, the Dart CLI resolver, the network wait and the live-GitHub contract in `tom_test_support`, the in-memory remote in `tom_core_storage`'s `testing.dart`, the fake provider run in `tom_llm`'s and the `WidgetTester` wait in `tom_ui_testing`'s are declared in no `tom_webwork_*` library or test — bare, with `Webwork` in place of `Tom`, or under the name Webwork's own copy had (`findWebworkRepoRoot`, `MemoryStorage`, `GitHubLiveConfig`, …). **D35-2R** keeps the D35 tool set closed: `tom_core_agentic`'s `agent_tools.dart` lets anyone construct an `AgentToolRegistry`, so Webwork constructs one, in `lib/src/agents/agent_tool_set.dart`, and derives every other set from it with `where`. **KDBX-STORE** keeps KDBX behind `tom_kdbx_store`: no package in the repository declares a KDBX library — `tom_kpasslib`, upstream `kpasslib`, or the retired `tom_kdbx` / `kdbx` — (in any dependency section, overrides included), and no file of one imports one, tests included; `tom_kdbx_store` is the one package that takes the library, under KDBX types of its own, Webwork asks it for Tom-named operations (`TomKdbxRecordStore`) and the store's types, and a test that needs another KeePass client's moves uses `package:tom_kdbx_store/testing.dart` (`TomKdbxForeignClient`). Directives are read as directives, so an import inside a string fixture is not a finding. **AGENT-SDK** keeps the AI transports behind Webwork's wiring: only `tom_webwork_ai` and the composition roots import `tom_core_agentic`'s `agent_sdk.dart` (the package itself is declared more widely, for `agent_tools.dart`), and every other package reaches AI through the `tom_llm` provider port. **REUSABLE** keeps the shared modules shareable: every package in `tom_modules` (the shared models and the Tom UI modules Webwork's reusable UI is) names no `tom_webwork_*` package and neither `kdbx` nor `appflowy_editor`, imports nothing outside itself, carries a BSD 3-Clause `LICENSE`, and — when a Webwork package depends on it — its default entry point exists and reaches neither `dart:io` nor `package:web`; test support (`tom_ui_testing`) is the one stated exemption from the last, an exemption naming no package fails, and a module only another application uses is checked for the rest only. **BROWSER-REACH** keeps the browser root free of what it never shows: `tom_webwork_web`'s package graph reaches neither the D36 Workspace browser (`tom_webwork_workspace`), the Markdown editor (`tom_md_editor`), its Mermaid view (`tom_mermaid_view`) nor any `flutter_inappwebview*` package. It is checked on the graph, not the imports, because tree-shaking drops unused code but a dependency's assets and web plugins ship anyway — a browser build that reached the Mermaid view carried `mermaid.min.js` and the webview's web plugin. The desktop roots hand the Workspace browser to `tom_webwork_desktop`'s device binding as a `WebworkDeviceWorkspace`, so that package never names it. **SECTION-HOST** keeps a section independent of the shell: no section frame or body — the frame and its source view, `tom_webwork_ui`'s `lib/src/content/`, the script body and its panel, and every content-type package and `tom_webwork_views` — names `WebworkAppState` or imports `app_state.dart`; they reach the application only through `WebworkSectionEditorHost` (the render scope's `host`, or `WebworkSectionEditorHost.of` above the frame), so a section renders in any host. Beside S8 and S8-R above: **S8-A**, the same obligation for the D11
§3 collaboration store, whose nine mutators return `Future<void>` and so leave a
direct caller with no way back — a human-authored annotation write goes through
`WebworkAnnotationEdit`, the §8.1 annotation panel and the D8 §3.3 todo
write-through alike, so the four callers it exempts are the four that are not
authoring at all. Then entry-point confinement, content-type
independence, interpreter confinement, the Webwork→Forge dependency direction
(D12 §8: CI-1 over every package in the Forge repository — `tom_editors_shared`,
`tom_md_editor` and `tom_yaml_editor` as well as the `tom_forge_*` ones; CI-2
that the adapter is declared in `tom_webwork_forge` and nowhere else; CI-3
following hosted dependencies through each Forge package's resolved graph as
well as path ones, so an unresolved Forge package fails rather than passes), the
D11 §5 rule that only a composition root may name a concrete annotation store or
container codec, the D5 §7 rule that only the serialize directory names the
visitor, **S7** the formula-engine home, **S2** reference construction, **S11** the rule that a
store's transport hooks (`loadAll`, `persist`, `retireSource`) are
`@protected` on the base *and on every override* — a caller reaching one gets
the transport without the bookkeeping its entry point owns — **D35-2**, the
rule that `tom_webwork_scripts` may not name the *full* D35 tool registry
(a script's set is that registry filtered by `needsExecution`, so the
agent → script → agent guard follows the declaration rather than a second
list) — **D31-16**, the rule that nothing under `lib/src/agents/` imports a
file of the collaboration store (or a barrel that re-exports it) or names a
declaration the store makes, the names discovered from the store's own files
(D31 §10, D13 §7: an agent mutates sections and performs no I/O on the
collaboration store, reads included) — **S5**, the rule that every class named as an index is an
instance of the one `TomIndex` contract — found in `tom_query`, and taken
directly or through a shared class that takes it, as `TomBacklinkIndex` does —
and declares a `build` factory, and that the todo, event and backlink indexes
are such instances — **S6**, the rule that a condition is read one way: only
`WebworkMatchCondition.lower` builds a `TomPropertyQuery` or `TomQueryTerm` in a
`tom_webwork_*` library, and none declares a predicate of its own —
**TEST-ROOT**, the one seam about tests rather than about `lib/`: no
test in any package derives a real directory by climbing a fixed number of
levels (`Directory('..')`, a `join` with an upward segment, `.parent` off the
working directory). A count is right at one depth, and what a test reaches for
up there is usually optional, so a wrong root is a skip whose stated reason is
untrue; `tom_test_support`'s `roots.dart` finds both roots by landmark. The
check matches the *shape* — a climbing literal inside a call that takes a path
— so a directive, or a locator inside a document under test, is left alone —
**TEST-DEADLINE**, the other seam about tests: a test file that spawns a child
declares a library-level `@Timeout(Duration(…))` at least twice the longest
wait it states (a `…startupTimeout:` argument or a `.timeout(…)` call), and a
per-test `timeout:` is held to the same ratio against the waits in that test.
Equal bounds are not a tie — the harness timer starts earlier, so it always
wins, abandons the body mid-wait and leaves a live child. A spawning file is
one that calls `Process.start`/`run`/`runSync` **or names a declaration from a
file that does**, in any package, so a suite that only builds a transport which
spawns is found as well — **AI-STATE**, the rule that no code, test, tool or
build file in this repository names the workspace's AI-state folder: the
repository can be cloned on its own and that layer is another repository,
present on a workstation and absent elsewhere, so a test that read it would
pass or skip by location. A check that needs both sides is a workspace script
(`_bin/check_change_vocabulary.py`, `_bin/check_fork_names.py`,
`_bin/check_fork_pins.py`). Comments count; markdown does not, so a README may
say where a specification lives — **S9**, one password exclusion: in the
trees that produce content from a section (`lib/src/serialize`, `search`,
`yaml`, `ai`, `scripting`, `agents` and `ops` here — the structure operations
copy, inline, extract and integrate content — and the whole of
`tom_webwork_scripts` and `tom_webwork_ai`) no file compares a type against
`password`. It asks `webworkWithholdsPasswordContent`
(`lib/src/model/password_exclusion.dart`). A table key or a switch arm naming
the type is left alone, and so is what a user interface offers — **S20/S33**,
the closed sets: D6 §2.2's blocks and §2.3's inline attributes are
`WebworkBlockType` and `WebworkDeltaAttribute` in
`lib/src/model/rich_text_sets.dart`, and outside that file no `lib/` writes a
block's name as a literal where a type goes, writes an attribute's name as a
literal, or declares a block of its own; neither set has a `script` member —
**CONTEXT-GAP**: no `State` in any package reads its `context`, or calls
`setState`, after an `await` with no `mounted` check between — through a
getter or a parameterless method as well as directly, which is the half
`use_build_context_synchronously` does not see
(`app_webwork/_agent_guidelines/context_across_await.md`) —
**PREFIX**, D2 §1.1/§1.2: every public type the five entry points export is
named `Webwork…` and every public function `webwork…`, except the names
another specification fixes (D34's `Formula*` types, `formula*` library
functions, `NativeFormulaBackend`, `SheetEngine` and the formula AST nodes,
D7's `CellAddress`, D32's `Script*` types), which are listed once, in
`prefixExemptions`; an exemption that no longer matches a declared name fails,
and so does a walk that finds no declaration at all —
**S27**, the DOM's distance from persistence: nothing under
`lib/src/scripting/` imports from `lib/src/store/` or `lib/src/yaml/` (or core's
barrel, which re-exports both), and nothing there uses an `@internal` member of
the section or the document, the names discovered from the two model files — so
the document snapshot an isolate receives is `lib/src/yaml/document_snapshot.dart`
and the scripting settings group's codec is `lib/src/settings/scripting_settings.dart`
(`ScriptingPermissionSet`), both outside the DOM's tree —
**D35-5.2**, consent: outside `lib/src/agents/agent_invocation.dart`,
`allowScriptExecution` is read only from an invocation or the tool context that
holds one, never by member or by key from a preferences group, a document or a
settings object, and has one spelling (`WebworkPreferences.excludedKey`, which
exists to be rejected); and `AgentInvocation.withScriptExecution` is
called from `tom_webwork_ui`'s grant dialog and nowhere else, so no token,
setting or origin has a call site to arrive through (D35 §5.2, §6.7) —
and the scripting framing vocabulary described next. `specification.webwork.docspecs.md` §6.8
classifies all 33 integration seams as mechanical, test or prose, so a seam that
is *not* audited says so rather than being missing.

`buildkit -p . :unreferenced` is the audit beside it, configured by the
`unreferenced:` section of this package's `buildkit.yaml`: every public
symbol a `tom_webwork_*` package exports from `lib/` — a top-level declaration
or a public member of an exported type — that no other `lib/` or `bin/` file
of this repository or the Forge repository names (Webforge,
`tom_webwork_webforge`, included). The audit is `tom_build_kit`'s;
the configuration and the allowlist are Webwork's. Built by tests and nowhere else is the shape it
was written for: a panel, a getter and a setting that each looked finished and
reached no user. A symbol a test needs to drive or observe what production
does internally is marked `@visibleForTesting` where it is declared — the
audit accepts it while a test names it, and the analyzer stops another
package's `lib/` from turning it into product surface. Anything else
unreferenced is listed in the configuration's `allow:` list with its reason
(release tooling, a package's documented API, or a surface a wave-1
specification requires for a consumer it does not ship), and an entry that
stops matching fails the run. `test/woneqrc9_unreferenced_exports_test.dart`
runs it on the real tree; `tom_build_kit` runs it on planted ones.

The package READMEs are audited the same way, by a test rather than a tool:
`test/woneqrc10_readme_claims_test.dart` holds every API-shaped name a README
puts in backticks to the code its package can reach, and the repository
README's packages table to the package directories
(`_agent_guidelines/readme_claims.md`).

```bash
dart run tool/check_package_seams.dart           # the forty-three boundaries
dart run tom_build_kit:buildkit -p . :unreferenced   # every export has a consumer
```

Both are the `:seams` stage of the manually driven CI
(`tom_webwork_build/ci.sh :seams`), which resolves every Forge package first so
the dependency-direction audit has graphs to follow.

The D5 one (S10, "one walk") is the same species as the two above it, one
subsystem over. §7 ends with "backends MUST NOT re-implement the walk", and
until `woneprpc20` that sentence was enforced only *inside* the visitor's own
file — which kept the visitor honest and said nothing about the four backends
`WebworkSerializeTarget` enumerates. The rule is now that no `lib/` file outside
`lib/src/serialize/` may **name** `WebworkSerializeVisitor`: not merely
construct one, because a backend holding the walker is one edit away from a
second walk with a second profile, and two profiles is how print output comes
to differ from copy-paste output. The emitters are pointedly *not* banned —
consuming the published IR is the design, and the type projections run the
plain-text emitter over their own blocks for §3.1 search extraction.

The D11 one is worth a sentence because it is the one entry-point confinement
cannot cover. Two of the three stores sit behind non-default entry points, so
S26 already keeps them out of the shell; `WebworkSidecarAnnotationStore` does
not, because a plaintext-only build needs it from the default barrel — which
leaves the single store a shell *could* construct being exactly the one D11 §5
names as the wrong answer, the silent fallback that writes a user's review
comments to a file beside the document while they believe they are filing
issues. The store list is discovered from this package rather than written down,
so a fourth backend is covered on the day it is added, and a renamed base class
fails the audit instead of emptying it.

The same rule covers `WebworkCollaborationContainerCodec`, one level down: a
codec decides which *file* a folder's annotations converge through (D11 §2), so
a shell that built the plaintext one for a folder holding an encrypted container
would create a second collaboration file beside the first — the §4.1
both-present state, manufactured. S26 does not reach it either, for the same
reason: the plaintext codec is in the default barrel because a plaintext-only
build needs it.

**A reversal that fails leaves the step whole, where it was, and says so.**
`DefaultUndoManager` (`tom_forge_core`) moves an entry between its stacks only
after the operation completes, and a composite puts back what it had already
applied before rethrowing — the manager's guarantee, held by its own suite.
Core adds two: `captureInverses` rolls back a half-applied inverse, so an undo
against a section a merge removed either happens whole or not at all; and
`WebworkUndoStack.undo`/`redo` never throw at a keypress — a refused reversal
(the document's, or a store's, escaping the entry as `WebworkReversalRefused`)
is reported through `onFailure` as a `document.reverse` / `annotation.reverse`
finding, and a delivery failure is still reported from inside the entry. A
mixed step is therefore atomic: neither half moves unless both do
(`test/woneprpd84_reversal_failure_test.dart`, `woneprpd8_…`).

**A group is bounded, not only the history.** The history holds 1000 entries
and a group is one entry, so `WebworkMutationGroup` keeps one field edit per
section — the first. A group is undone newest-first, so that edit alone decides
the section's fields; dropping the later ones changes no undo, redo or failed
run's rollback. Measured at a script run's mutation budget, one entry had held
+451 MB (a rewrite loop) and +1.8 GB (an append loop); both now hold one body.
`tool/measure_group_retention.dart` repeats the measurement.

## Stamping a template (D27 §3)

`webworkInstantiateTemplate` is the twelfth D2 §2.3 operation: a deep copy of a
template's subtree under fresh UUIDs, slotted under a parent, returning the new
root's id. It composes `attachSection` and `setChildren` inside one group, so it
is one undo entry, emits the ordinary `added` / `childrenChanged` events, and
adds no mutation kind.

The subtree is what the template's internal **child slots** reach; a password
section is never copied (its slot keeps pointing at the original). A reference
is remapped iff it is internal and its target was copied — in child slots
(keeping `embedded` and `alias`), `webwork_embed` blocks, sheet section cells,
the sheet a formula names, and script embed markers — and everything else is
copied verbatim, a broken reference included. The template is only read.
`clearTemplateFlag` (default true) leaves the instance root an ordinary
section. From another open document, pass it as `source` with a `resolver`
that places both documents: every reference the copies hold is then written
as the receiving document reads it (D1 §4.1) — one that leaves the copied
subtree names the source document relative to the target, one the template
held into a third document is re-relativized from the target, one back into
the target becomes internal, an absolute one stays absolute, and one that never
resolved from the source (another storage backend) is kept as written. A stamp
whose references would have to cross into another backend is refused before
anything is written (`WebworkTemplateRefused`); a resolver that cannot place
the source is an `ArgumentError`. The copies bring their images (D21 §8).
`webworkTemplateSubtree` answers which sections a stamp copies, in the order it
mints their ids — what the D32 DOM uses to mint them before its command
crosses an isolate, so a script's replica and the owner end up with the same
sections. Placeholder substitution (D27 §4) is wave-2 work and not performed.

## Integrating references on save (D5 §4)

`webworkIntegrateReferences` turns external references into internal content.
The save flow hands it a list of `WebworkIntegration`s — a source locator as
the resolver keys it, the section UUIDs to bring in (null: every section the
saving document references there), and `deep` or `shallow` per source — plus
the resolver it reads the sources through and whether the saving document is
encrypted.

- **Collect.** `shallow` takes exactly the selected sections; `deep` follows
  them through child slots **and** body references — `webwork_embed` blocks,
  sheet section cells, script markers (`webworkOutgoingRefs`).
- **Dedupe.** A UUID the saving document already holds, or one an earlier
  integration in the same set copied, is kept as it is: the existing copy wins
  and is never overwritten (`dedupedIds`).
- **Rewrite.** Every reference is resolved from the document that holds it.
  A reference to a collected section becomes `#<uuid>` — a slot and the body
  reference beside it together (`webworkRemapBodyRefs`, the rewriter template
  stamping uses too). From a copy, a reference to an uncollected section of
  the source becomes `<source>#<uuid>`, and one into a third document stays
  external with its locator re-relativized against the saving document
  (`webworkRelativeLocator`); one back into the saving document becomes
  internal.
- **Passwords.** A plaintext document never takes a password section (D10
  §3.4): it stays an external reference and is reported in `keptExternal` as
  "kept external: passwords cannot be integrated into a plaintext document".
- **One act.** The whole set is one undo group. Every source, selected section
  and backend is checked before the first write — `WebworkIntegrationRefused`
  for a source that cannot be read or a selection that is not referenced,
  `WebworkReferenceRefused` for a source on another storage backend — and any
  later failure rolls the whole set back.

`webworkIntegrationSources` lists what a dialog offers: every external document
the saving document references (across storage backends and self-references
left out), with the sections it references there and the document when it is
loaded. `webworkPreviewIntegration` runs the same plan without writing, so a
dialog can say what a selection would keep external.

## Who points at a section (D26 §2)

`WebworkBacklinkIndex` answers which child slots, across the **open**
documents, point at a section: `backrefsOf(locator, sectionId)`,
`hasBackrefs`, `forwardRefsOf`, and a `changes` stream. The index is
`tom_query`'s `TomBacklinkIndex`, read through `WebworkRefSource` (a
section's child slots) and fed D2 §8.2 events by `applyEvent`. Each `TomBackref`
carries the referrer (`sourceLocator`, `sourceId`), the slot's position, its
`embedded` marker and its `alias`, plus the target it resolved to. Targets are keyed by `(locator, sectionId)`, not by
bare UUID: a relative locator in a slot is resolved against the document
holding it by `webworkAbsoluteLocator`, the inverse of
`webworkRelativeLocator`.

It is derived and never persisted. An edge exists while the document holding
the slot is open; one whose target is not open, or not there, is pending
(`isPending`) and never dropped. `openDocument` / `closeDocument` move a
document in and out, and `applyEvent` folds a D2 §8.2 event in by replacing
the section's outgoing edges from its current slots — so insert, move, alias
edits, undo and merge are one path. It is the third instance of the D2 §6a
index contract: an entry is one edge, and `query` filters edges by their
source section's type and categories.

## Decks (D22 §3, §8.1)

`webworkSlideList` builds the slide-list IR — the `(sectionUuid, slideIndex)`
sequence a presentation view and every exporter consume. It is a filter over
the serialize visitor's own page stream, not a walk of its own: the root's own
page is slide 0, child sections follow depth-first, an embedded section stays
inside its host's slide. Under `filter: slides` only sections marked
`presentation.slide: true` become slides. A broken ordinary reference keeps its
slot as a placeholder under `all` and is skipped with a warning under
`slides`. A password section is never a slide, and a password **root** is an
empty deck — stricter than print, which shows its Title.

`webworkRenderPresentation` is the D5 §8 presentation profile over that IR: a
self-contained HTML deck, one `<section>` per slide and one slide per printed
page in the 16:9 or 4:3 box, speaker notes never on the face. It takes the IR
and no document, so an exporter cannot walk the tree. A `#RRGGBB` background is
drawn; a template id or an asset id travels as `data-background`.

## Later-wave backends (D5 S21/S22)

The page stream is a published IR. `webworkRenderBackendStream` returns the
`WebworkSerializedStream` for a `WebworkBackendTarget` — `office` (D23) or
`htmlSite` (D29) — under the same visitor, projections and password exclusion
as every other entrance, so a backend this build does not have consumes the
page IR (and the slide-list IR through `webworkSlideList`) without naming the
visitor (S10). `WebworkExportBackendAvailability` is the S22 report a caller
decides link-vs-warning from: total over its target enum, each line available
or unavailable with a reason. `forPrint` reports the §8 destinations from what
the host can do, and the shell's print flow reads it; `forBackends` reports the
office and site writers, which wave 1 does not have.

The board grammar carries D19's two positions: `tag` as the last `match:`
facet (an item facet over the todo's `tags`) and the `milestone: { target }`
block on a manual column, in the key order `name, match, manual, milestone,
sort, order`. Only their shape is wave 1.

Three board rules live in the model rather than in the widget. A facet value is
a scalar or a flat list — a mapping or nested list (`{not: x}`) is refused,
never stringified. An anchor sits in **at most one** manual column: the codec
refuses a duplicate on read and on write, and `WebworkBoard.pin` moves an
anchor out of the column it was in, so a pin is one body write. And an empty
`match: {}` shows **nothing** on a board, while the index query keeps reading an
empty condition as "no filter". `WebworkBoardProjection.scopeOf` is the D8 §6.1
scope: what the tree reaches from the root through every child slot, other
documents' sections included through a `WebworkDocumentResolver`, in tree
order; a section the map holds and no slot reaches is not projected, and a pin
resolves over the same scope.

`TomTodoStatus` has the workspace schema's values, `decision-needed`,
`failed`, `waiting-for-repeat`, `group` and `none` included (open statuses; a
VTODO carries each of them, like `not-started` and `blocked`, as
`NEEDS-ACTION`). A C3 item round-trips the repeat
fields (`repeat`, `next_repeat`, `repeat_count`) with the rest of the shared
model; nothing in Webwork computes the next repetition. The workspace script `_bin/check_todo_model.py` holds both
enums and the field names to `_ai/schemas/yaml/todo.schema.json`, which this
package may not read.

## The table of contents (D2 §6)

`WebworkTocVisitor` walks the rendered tree depth-first, pre-order, following
child slots in list order and driving a pluggable `WebworkTocGenerator`; each
call is handed a `WebworkTocPlace` — depth, `WebworkTreePath`, the rebased
heading and whether the slot is `embedded`. Every entry's heading comes from
`WebworkRebasedHeading` (below), so the TOC and print name the same level and
clamp at the same place. An **embedded** slot is part of its host's page: it
carries its body and its own embeds, not its child sections, so below an
embedded slot the walk follows embedded slots only — what the serialize visitor
and the embed frame draw. A reference resolves in the document that holds it,
so the children of a section reached through an external reference resolve in
that section's own document. `WebworkTocGeneratorKind` declares the generators
the roaming `tocGenerators` preference can name — `headlines` (shipped),
`figures` and `citations` (declared, deferred) — and `generate` runs the
shipped ones over one walk.

## Where a heading lands, and where an indent does (D5 §6)

`WebworkRebasedHeading` is the one place a heading's level is decided:
`min(H + n, 6)`, and whether it had to be clamped. The two travel together,
because a heading deeper than six is not a level-6 heading. It is a bold
paragraph, and a caller handed only the number cannot tell the two apart. The
serialize visitor and the on-screen frame both ask it, so the exported
document and the screen draw the same line.

Indents compose additively. A `WebworkEmbedBlock` records the list depth of
the position it sits at (`indent` — an embed nested under a list item is one
deeper), and the visitor moves every paragraph and list item of the expanded
section by it, once (`webworkIndentedBy`): a nested embed carries its own
composition, so three levels down nothing is counted twice. An emitter draws
each block at its own indent and never adds the embed's.

## What is unsaved, and what a refusal says

**The document knows which sections are unsaved.**
`WebworkDocument.unsavedSectionIds` is collected from the document's own §8.2
events — user and undo writes, not loads or merges — and reset by `markClean`
exactly when `dirty` is, so every write path feeds it without knowing it
exists. It is what the D4 §4.5 close prompt lists. A removed section stays in
it by id; a change to the document's preferences dirties it without naming a
section.

**The history knows whether an entry is unsaved.** `WebworkDocument.saveCount`
counts every time the document is brought level with what is stored, and a
history entry notes the count when it takes effect. `WebworkUndoStack
.hasUnsaved(label)` is therefore a comparison of two numbers: true for an
entry that is in effect and took effect after the last save. Undoing it
withdraws the answer and a save by any path retires it. The shell asks it
whether a conflict resolution (`webworkResolveConflictLabel`) is among the
changes a close would discard.

**A refused lifecycle command is one notice.** `webworkStorageFailureNotice`
turns whatever an open, a create or a save met into a
`TomDiagnosticNotice`: the storage layer's own sentence to show, and
fields to log that carry the locator and the failure's type and never the
sentence. A format refusal (`WebworkVersionException`,
`WebworkNameCollisionException`, `TomMergeRefusedException`) is shown in
its own words. `webworkStorageFailureIsRetryable` is true only for a backend
that did not answer or asked to wait.

## Which form a file is (D12 §2.1)

`WebworkDocumentFormat.probe(locator, bytes)` answers which single-file form a
file is, beside `fromLocator`, which every store uses. The extension selects
the form and the bytes confirm it: a `.webwork.zip` must be a ZIP holding the
bundle manifest, a `.webwork.kdbx` must carry the KDBX signature. A plain
KeePass database named `*.kdbx` is never claimed. The `webwork.*` meta data
that tells a Webwork container from a KeePass database is encrypted, so no
probe reads it; the KDBX store checks it when it opens the file. A container
that lacks **either** `webwork.rootEntry` or `webwork.formatVersion` — a
KeePass database named `*.webwork.kdbx` is the case — is refused with a
`WebworkForeignContainerException` naming the file and the missing key. It is
a `WebworkFormatException`, so every caller that reports a broken container
reports it; its own type lets a host that claimed the file by name and bytes
(Forge's `openUri`) decline it rather than report a failed open.

## A script's source is a block scalar (D1 §3.4 rule 4, D33 §2)

`WebworkSectionCodec.encode` writes every string by D1 §3.4 rule 4 — plain or
double-quoted — except the one designated block-scalar key of format 1.0,
`content.source` of a `script` section, which is a YAML literal block scalar
(`tomEmitYamlDocument(blockScalarPath: WebworkSectionCodec.scriptSourcePath)`,
`tomEmitLiteralBlock`):

- `|` when the source ends with a newline, `|-` when it does not; never `|+`.
- Every content line, an empty one included, sits two spaces deeper than the
  `source:` key (column 4 under `content:`).
- An explicit indentation indicator when the first line is empty or begins
  with a space — `|2` / `|2-`, because YAML counts the indicator from the
  indentation of the mapping that holds the key, not from column 0.
- `source: ""` for an empty or whitespace-only source.

Because the fragment is the same bytes in both modes, a script fragment is
byte-identical in a bundle file and in a KDBX `webwork.content` field.

A reader is lenient: a quoted, folded or differently indented `source` loads,
and the next save rewrites it canonically. Writers are strict, and every
writer — the editor, D5 extraction and inlining, the D32 DOM (`ScriptView` and
`setContent`, so the D35 agent tools too) and generated text — runs the source
through `webworkNormalizeScriptSource` (D33 §2.4: `\r\n`/`\r` → `\n`, leading
tabs → two spaces, trailing whitespace stripped, at most one trailing newline;
whitespace-only → `''`). The codec applies it once more as a backstop; reading
never does.

A tab in a block scalar's **indentation** makes a fragment ill-formed YAML.
`WebworkSectionCodec.decode` reports it as `WebworkBlockScalarTabException` with the
line, and both stores turn that into a **per-part** load error
(`WebworkDocument.partLoadErrors`, each a `WebworkPartLoadError` naming the
container, the part file or entry UUID, the line and the cause) while the rest
of the document loads. Saving back into the same container leaves the broken
part — file and manifest binding, or KDBX entry — exactly as it was; a save
into another container cannot carry it, and the error stays on the document
(a clone carries it too) for a UI to say so. A reference to the section
resolves to nothing, and `unresolvedFrom` reports it as `unreadablePart`
with the error attached, so a renderer can tell a file to mend from a
reference to fix. **The root part is the exception**: a document whose root
cannot be read has nothing to open, so both stores refuse the load with a
`WebworkFormatException` (`WebworkPartLoadError.rootRefusal`) whose
`location` is the container and whose message names the part, the line and
the cause — rather than loading a document whose `root` throws later.

## What a bundle left out (D1 §5.3, §9.3)

A plaintext save strips password sections and every reference to them, so the
bundle it writes is consistent and looks complete. The manifest's `warnings:`
list is the only place it says otherwise, and it is **standing**: a save
writes what the old manifest held together with what it collected itself, so
opening the bundle and saving an edit does not erase the record.

A load hands the list to the document as `WebworkDocument.storedWarnings`.
`webworkStrippedHeadline` reads the section's headline out of one entry. A
save's own result carries only what that save did. A KDBX container strips
nothing, and a document read from one has an empty list.

## What a load and a save check (D1 §2–§10)

**A structural problem is a `WebworkFormatException` that says where.** A
bundle with no manifest, a manifest that names no root, a section file whose
`id` is not the one the manifest maps it to, a fragment that is not YAML or
lacks `id` / `type` / `created` / `modified`, a bad `$ref`, a KDBX container
with no `webwork.rootEntry` or no `webwork.formatVersion`, and a section entry
with no `webwork.content` are
all refused on load with a `WebworkFormatException` whose `location` is the
container's locator and whose `sectionId` names the section, where one applies
(D2 §8.3). A KDBX entry with no `webwork.type` is not a section entry at all —
the type is what makes it one — so it is skipped and kept, not refused.

**A type this build does not know is an opaque section, not an error** (D6 §1,
D1 §2.2). A fragment whose `type:` is none of the nine loads as
`WebworkSectionType.unknown`: `typeName` is the name it was read with,
`opaqueFragment` the text it was read from, and the codec writes that text
back **byte for byte** — so a section a later build wrote survives a load and a
save, in a bundle and in a KDBX container, and across a §9 conversion. Only
`id` is required of it; `headline`, `categories` and the stamps are read where
they have the §3.1 shape, and `children` are not read at all. In a KDBX
container the discriminator is the fragment: an entry of an unknown
`webwork.type` whose `webwork.content` is a mapping with that `type` and the
entry's own UUID as `id` is an opaque section; anything else under an unknown
type (a later wave's reserved entry) stays a non-section, skipped and kept.
`unknown` is an enum member, not a separate model, so every table keyed on the
type — projections, extractors, extraction targets, generated-text appliers,
script views, the registry — answers for it at compile time, and the document
carries an opaque section through merge, clone and save like any other. It is
**never authored or edited**: `tryParse` never returns it,
`WebworkSectionType.authorable` (what a picker or an agent offers) leaves it
out, `createSection` refuses it, and every field write and slot write the
mutation API makes refuses it with a `StateError` and leaves the document as
it was. It can be shown, moved (its slots belong to other sections), deleted
and saved. It prints as `[unsupported section type "<name>"]`, contributes its
headline and nothing else to search, and the published section schema
(`.tom/json-schema/webwork-section.schema.json`) accepts any non-empty `type`,
constraining the nine it knows.

**The root is a section.** A bundle manifest whose `root` is not a key of
`sections`, or a KDBX container whose `webwork.rootEntry` names no root-group
section entry, is refused on load with a `WebworkFormatException` naming the
container; a save of a document whose root is not one of its sections is
refused the same way, before anything is written (§2.1, §5.3). A root part
that fails to load (D33 §2.5) is refused the same way too, naming the part and
the line.

**Case is never identity.** Every section UUID a store reads — manifest keys
and `root`, a fragment's `id`, the UUID part of a `$ref`, the KDBX
`webwork.rootEntry`, the ids of `conflicts:` records — comes back in canonical
lower case (`webworkCanonicalSectionId`, §2.3). Only a UUID-shaped value is
touched. `WebworkRef.parse` splits at the **last** `#`, and rejects a missing
`#` or an empty UUID with a `FormatException`; inside a fragment that rejection
is a `WebworkFormatException` whose `sectionId` names the section (§4.1).

**The fragment is emitted from a declared table.** `WebworkSectionCodec.fields` is
the §3.1 field-order table (seam S1): one `WebworkFragmentField` per common
field, `id` to `source`, a null value omitting the key;
a private table of the same shape does it for a children entry (`$ref`,
`embedded`, `alias`). The manifest's `sections:` map is sorted by id. Rule-4
quoting escapes `\\`, `\"`, `\n`, `\t` and `\r` by name and every other
non-printable code point (C0 and C1 controls, DEL, U+2028, U+2029, U+FEFF, a
lone surrogate) as `\uXXXX`, so any string round-trips in any field.

**Field 11 is the external anchor** (`WebworkSection.source`, arc seam S18):
one string in an open `<scheme>:<rest>` namespace — `mail:acct/INBOX/42#2`,
`msg:…`, `web:https://…`, `ical:<UID>`, or a scheme no build knows yet — saying
which external object a section was ingested from. It is emitted last, after
`template`, and round-tripped verbatim in both containers (the KDBX
`webwork.content` is the same fragment). It is validated only as a scheme (a
letter, then letters, digits, `+`, `-`, `.`), a colon and at least one
character (`webworkIsSectionSource`): the model and the D2 call refuse anything
else with an `ArgumentError`, a reader with a `WebworkFormatException`. A
password section never carries one — the writer withholds it, a reader ignores
it, `updateSource` refuses it — and a stamped template copy does not inherit
one, because an anchor names one external object. `WebworkDocument.updateSource`
is the D2 edit (an ordinary undoable `metaChanged` write, null clears it), for
a connector that re-anchors an import; the shell's source view shows the field
and refuses a change to it. **`webworkIngestGroup`** is S18's reusable ingest
operation: it creates a batch of `WebworkIngestItem`s — each slotted under an
existing section or an earlier item, each with its anchor — as **one** D2 group
over `runGroup`, so an import is one Undo and a batch that fails part-way
leaves nothing. It checks every anchor, and refuses a password item, before the
first write.

**A writer refuses what it could not read back.** Every fragment a store
writes — a bundle file, a `.history/` snapshot, a KDBX `webwork.content` — goes
through `WebworkSectionCodec.encodeChecked`, which decodes and re-encodes it and
throws a `WebworkFormatException` naming the section when the bytes differ
(§3.4). The checks run before the container is touched. A part whose stored
bytes already equal its fragment is not rewritten and not re-checked.

**Password notes are native.** A password section's `content.notes` is written
to the KDBX entry's `Notes` string field and read back from it
(`WebworkKdbxStore.keyNotes`), beside UserName, Password and URL (§6.2, §7.6).

**Directory ↔ ZIP is a file copy** (§9.2). `webworkRepackageBundle(from, to)` copies
every file of a bundle — manifest, sections, `assets/`, `.history/` — byte for
byte into an empty medium; nothing is decoded and `version` does not move. It
refuses a source with no manifest and a non-empty target. The directory pair
is `webworkZipFromDirectory` / `webworkDirectoryFromZip` in
`tom_webwork_io.dart`.

**Save as converts** (§9, D4 §4.4). `WebworkDocumentStore.convert(open,
target)` writes an open document, as it is in memory, to a new container at
`target` in `target`'s format, and touches neither the source container nor the
source handle — what it writes is a copy of the model, so a refused write
leaves the open document as it was. Every section keeps its UUID; internal
references are never rewritten. Between the two plaintext forms the target is
seeded from a byte-for-byte copy of the stored source when the source is still
at the revision the document was read from: a document with no unsaved changes
*is* that copy (`version` unchanged, `repackaged: true`), and one with unsaved
changes is saved over it like an ordinary save, so the source's `.history/`
comes along and only changed sections are rewritten. KDBX on either side, or a
source that moved on since it was read, is serialized whole into an empty
target, whose history starts there. It refuses the source's own locator, a
format no codec handles, and a target where something is already stored. The
result carries the handle the document goes on under — the same model, the
target's head, the target's content as merge ancestor — and
`webworkConcludeConversion` brings the model level with it: a plaintext target
holds no password section, so `webworkDropPasswordSections` removes them from
the model; then version, format version and asset history are the target's and
the model is clean.

The locator housekeeping is two operations, each one undo group and each
rewriting slot and body references together. `webworkRelocateReferences`
re-relativizes a document's own locators for a move (a locator naming the
document itself follows it; one on another backend is left as written);
`webworkRetargetReferences` points another document's references at the
converted one, keeping a relative locator relative and an absolute one
absolute. `WebworkDocument.runProvisionalGroup(label, prepare:, settle:,
conclude:)` is the model primitive a Save as runs in: the prepared edit is kept
only if `settle` answers, and is withdrawn otherwise — dirty state included,
when nothing else wrote meanwhile.

**An older major is migrated on load** (§10). Both stores take a
`WebworkFormatMigrations` registry (`WebworkFormatMigrations.none` by default
— 1.0 is the first major) of `WebworkFormatMigration`s, one per major step,
each rewriting a decoded fragment mapping. A load of an older major applies the
chain to every fragment it reads, returns the document in the current format
with `WebworkDocument.migratedFrom` set, and writes nothing; a missing step
refuses the load with a `WebworkFormatException` naming both versions. The
first save is the migrating write: it stamps the current version, and every
part the migration changed is rewritten through the ordinary save, which puts
the pre-migration bytes in `.history/<uuid>/` (mode a) or the entry's history
(mode b) first.

## The asset store (D21 §3)

A document's embedded graphics live in `WebworkDocument.assets`, a
`TomAssetStore` (`tom_core_storage`) of content-addressed `TomAsset`s over
`webworkAssetTypes`, the six image types of format spec §5.6: the id is the
lowercase hex SHA-256 of the exact bytes (`tomSha256Hex`, the product's one
hash), so identical bytes are one asset however many `webwork_image` blocks
name it. `ingest` takes the document's `TomObjectCeiling` as a required
argument, because D21 §3.4 makes the per-asset ceiling a MUST **at ingest** —
an image over it is refused before anything is stored.

The store is **not on the change stream**. A user changes `webwork_image`
blocks, which are section content and go through the D2 §2.3 API like every
other write; the store only holds the bytes they may name. Its population
follows from the blocks at **save**, never inline: an asset is live while a
live section references it (`webworkReferencedAssetIds`), and a save retires
the rest into the container's history area. That is what makes undo safe
without the store taking part in undo — deleting a block and undoing it before
the next save finds the asset still here, and undoing it *after* a save brings
it back from the history area (`reviveReferenced`), under the same id.

Both serializations hold the same assets under the same ids, each through the
layout its storage package provides — `tom_core_storage`'s
`TomAssetBundleLayout` and `tom_kdbx_store`'s `TomKdbxAssetEntry`; Webwork
supplies only which ids its sections reference:

| | Bundle (§5.6) | KDBX (§6.6) |
| --- | --- | --- |
| Live bytes | `assets/<id>.<ext>` | binaries on the reserved entry `…-000000000021`, keyed by id |
| Metadata | manifest `assets:` map `id → {file, mime, kind, bytes}` | the entry's `webwork.content`, `id → {mime, kind, bytes}` |
| Retired bytes | `.history/.assets/<id>.<ext>` | the entry's history — one snapshot per save that changed the set |
| Retention | append-only (outside §8.2's depth) | the entry is exempt from §8.2 pruning |

Converting moves the bytes file ↔ binary with the id unchanged. A bundle's
bytes are read **when first needed** — opening a GitHub bundle downloads no
image, and saving back into the same container writes none, since an existing
`assets/<id>.<ext>` holds exactly those bytes. They are verified against the id
on that first read; a KDBX container already holds them decrypted, so it
verifies on load. Either way a mismatch is `TomAssetCorruptException`,
while an asset that is simply **absent** resolves as `TomAssetMissing` —
the §2.2 placeholder, never a load failure. `resolve` answers live, then
historical, then missing.

A section that arrives from another document — `webworkIntegrateReferences`, a
cross-document inline — brings the assets it names; a merge takes the union of
both sides, which cannot conflict because one id is one byte sequence.

The `webwork_image` block's one-of rule (exactly one of `asset` / `url`, a
`kind`, a vector only as an embedded asset) is `webworkImageBlockProblem`. A
block that breaks it projects as a `WebworkMarkerKind.invalidImage` marker
carrying its raw attributes; the node itself is never rewritten. A valid one
projects as a `WebworkImageBlock` naming the asset or the URL and never
carrying bytes (D5 §7), and the HTML emitter draws a reference rather than an
`<img>` — an external URL is never fetched, and an asset id is not an address.
Drawing the image is D21 §7's exporter work.

## The `web_embed` block (D29 §9, reserved)

`web_embed` — external HTML or a provider iframe, distinct from the
section-transclusion `webwork_embed` — is reserved in wave 1: no surface
writes one (`TextView.insertBlock` refuses it). A stored one is read safely
everywhere, and the wave-4 authoring and publishing flows add a surface and no
rule.

- **Model.** `webworkWebEmbedBlockProblem` holds a block to D29 §9.2: `mode`
  `html` or `iframe`, exactly the matching one of `html` / `src`, a string
  `caption`, and an `iframe` `src` that is absolute `https`, has no user info
  or port, and names a host on `publishing.embedHosts` exactly. A block that
  fails is **kept as stored** and projects as a
  `WebworkMarkerKind.invalidWebEmbed` marker that names the problem and never
  echoes the stored values.
- **Sanitizer.** `webworkSanitizeEmbedHtml` is pure Dart with no dependency,
  because it does not trust its parse: it rebuilds the fragment from the
  tokens it kept — allowlisted tag names spelled by itself, allowlisted
  attributes, every value quoted and escaped, every text character escaped —
  so a parse differential can lose content and never inject it. URLs are
  judged in decoded form and written back from that form, so
  `jav&#x61;script:` is judged as `javascript:`. `script`/`style`/`svg`/`math`
  and the like go with their content; `style`, `class`, `srcdoc` and every
  `on*` attribute go; an iframe carries a fixed `sandbox`. The result has the
  rebuilt `html`, its `text`, and a `WebworkSanitizationReport` of every drop
  by kind. It runs **on store** (`webworkNormalizeTextBlocks` rewrites a valid
  `html` block's fragment and hands non-clean reports to `onSanitized`) and
  **on render** (the projection sanitizes again and warns on the stream when
  that removed anything). `WebworkWebEmbedBlock` has a private constructor;
  `WebworkWebEmbedBlock.sanitize` is the only way to make one.
- **Per target.** The visitor decides once, through
  `WebworkSerializeTarget.rendersLiveEmbeds`: print, presentation and
  htmlSite keep the sanitized embed (a `<figure class="webwork-web-embed">`
  in the HTML flavor); clipboard, office and the model context get its
  `degraded` form instead — caption, a plain link to `src` (an `html` embed's
  text), and `webworkWebEmbedOfflineNote`. No emitter and no projection knows
  the target, so there is no second walk. The app's read-only body draws the
  degrade form.
- **Hosts.** `WebworkPublishingSettings.embedHosts` (the D3 §1.2 `publishing`
  group) is the whole iframe allowlist, `webworkDefaultEmbedHosts` when
  absent; an empty list admits no iframe. `webworkRenderPrint` and
  `webworkRenderBackendStream` take `embedHosts` and pass it through the
  profile. In wave 1 no caller passes the setting: every render sanitizes
  against the default list, and the group is a reserved store whose first
  reader is the wave-4 publish and authoring flow.
- **Publish root.** `webworkPublishRootRefusal(section)` refuses a password
  section as the root of a publish (D29 §11), for the wave-4 publish flow.

`test/woneqr57_web_embed_reservation_test.dart` holds all of it, including 45
hostile inputs (script and event handlers in any case, `javascript:`/`data:`
URLs plain and entity-encoded, nested iframes, `srcdoc`, `svg`/`onload`,
style expressions, unterminated tags), each also checked for idempotence.

## The storage port (D3 §2)

`TomStorage` is what a document is read from and committed to. It, the media,
the on-disk cache and the commit journal below are **`tom_core_storage`'s**
(`tom_ai/core/tom_core_storage`, BSD-3), which this package builds on; what is
Webwork's is the document format above them — the bundle store, the codecs,
the document store. The GitHub backend is `tom_core_storage`'s too
(`github.dart`, `TomGitHubStorage`); Webwork's roots build it with
`commitMessagePrefix: webworkCommitMessagePrefix`, so its commits read
`webwork: save <name>`. Four of the port's properties are
decisions rather than plumbing.

**A `TomBundleMedium` carries bytes, and text is the convenience.** `readBytes` /
`writeBytes` are what an implementation supplies; `readString` / `writeString`
are utf8 over them, defined once on the base class so no medium can encode a
section file differently from another. It was a keyed *text* medium until
woneprpc51, which left D21 §3's content-addressed assets — `assets/<id>.<ext>`,
inside the same bundle — with nowhere to live. Nothing about the plaintext
format changed: a section YAML is still written and read through the string
pair and is still utf8 on disk.

**Every member is asynchronous, and that is what makes a save cheap.** A
synchronous medium forced `TomStorage.readBundle` to pre-fetch the whole
container before handing it over — it could not go to the network when asked,
so everything had to be there already, `.history/` included. The cost of a save
therefore grew with the document's entire edit history and never shrank: a
one-word edit to a 200-section document with a year of snapshots fetched
thousands of blobs to decide it needed to write one. Asynchronous, a medium
reads a member on demand, so a save costs the manifest plus the sections it
actually compares — proportional to the document, not to its past. The
interface is the load-bearing part: the selectivity could have been pushed into
`readBundle` (fetch the manifest, then only the blobs it names), but that
teaches the storage layer the format's file layout, which is a seam otherwise
kept clean. `readBundle` returns a `TomReadOnlyBundleMedium` on both tiers,
because a lazily-read container is a view of a commit and writing through it
would write behind the CAS.

One consequence is a behaviour change rather than an optimisation: a Git-LFS
pointer is now refused when the offending **member** is read, not when the
bundle is opened. That is the better contract — an LFS-stored `.history/`
snapshot no longer fails an open of a document whose live sections are all
ordinary blobs — and the diagnosis is unchanged, still naming the
bundle-relative path identically across both transports.

**A write is atomic, by contract.** A reader sees a file's previous contents or
its new ones, never a prefix — stated on `TomBundleMedium` rather than offered as
an opt-in `writeBytesAtomic`, because no caller wants a torn file and an opt-in
safety primitive is one the next caller forgets. The sharp case is the D3 §4
commit journal, which rewrites its whole file on every mutation and exists to
survive a process death: a truncated YAML does not parse, and an unparseable
journal is indistinguishable from an empty one, so the queue would be lost in
silence. The same argument covers `webwork.yaml`, which is the map from section
UUIDs to files. The map-backed and IndexedDB-backed media satisfy it in one
step (a single `put` in its own transaction); the directory-backed one writes a **sibling** temp — rename is only atomic
within a filesystem — fsyncs it, and renames over the target. A crash-left temp
is invisible to `listFiles` and swept by the next write to the same path: one
without the other is either a file that lives for ever or a stray entry read
back as a section.

**A local multi-file commit is atomic.** `TomLocalFileSystemStorage`
(`tom_core_storage`'s `io.dart`) stages every write as a `.tom-tmp` sibling,
then records one intent file, `.tom-commit.json`, naming every rename and delete — written to a temp and
renamed, so it is whole or absent, and that rename is the commit point — and
only then applies them and removes the intent. A crash before the intent leaves
the container as it was; a crash after it is finished by the next access, reads
included, so a reader sees the old container or the whole new one and never a
mixture. `headOf`, `list` and `readBundle` never count a temp or the intent, so
a crashed save does not move the head and turn the next save into a conflict;
the next commit sweeps the temps. `TomLocalCommitProbe` is the seam a test
fails a commit through (WONEQR36-B1…B5).

**A Git-LFS pointer is refused, not delivered.** A repository is an ordinary one
that other tools push to, and a client with the filter installed leaves ~130
bytes of pointer where the content should be — a blank image, or a YAML parse
error pointing nowhere near the cause. `TomLfsPointer` / 
`TomLfsObjectException` name the path and the real object size. One parser
across both backends, because the bytes are the same question wherever they came
from; only the *remedy* differs and is supplied by the backend. Webwork ships no
LFS client: that is a separate protocol with its own authorization, and the
honest answer is a clear refusal.

**`maxObjectBytes` has a consumer.** `TomObjectCeiling` is D21 §3.4's
`min(configured, backend)`, and `WebworkDocumentStore.objectCeilingFor` is the
ceiling §4.3 step 2 hands `TomAssetStore.ingest` — it resolves
`storageFor(locator)`, so "the document's own backend" is
structural rather than a caller's discipline and two documents open side by side
legitimately have different ceilings. A **null** backend ceiling means "no limit
of its own", never "skip the check". A save enforces the backend ceiling and
*only* that one, before the upload loop: a document that arrived carrying a
large asset must still be saveable wherever the backend can take it, because a
save is not authoring.

**`commit` reports progress, optionally.** GitHub's git-data path takes one
request per blob — invisible for text-sized documents, and between 7 and 27 s
for a D21 asset near the blob ceiling (measured at ~1.5 MiB/s in August 2026
and at 4.7 to 5.9 MiB/s on 2026-09-30). About five seconds more pass after the
last object, while the tree, the commit and the ref are written. `TomCommitProgress` is announced
before each object and counted after. Granularity is per object and that is a
real limit rather than an oversight, which is why the report carries
`currentPath` and `currentBytes`: for a single large asset the bar does not
move, and naming the object is what separates "working on something large" from
"hung". Intra-object progress needs a streamed request body, and a consumed
stream cannot be re-sent, which would break `GitHubRetryPolicy`'s replay.

**A lost race does not imply a container to re-read.** `WebworkDocumentStore`
converges after a refused commit by asking for the container's head first. With
no head there is no container — a first save, or a document deleted remotely
since it was read — so nothing is read or merged and the retry writes every
section. The GitHub backend's compare-and-swap is on the branch, so a stranger
saving a different document is enough to lose it. Absence is never inferred
from a failed read: a container that is present and unreadable fails the save.

**`withinPass(body)`** is a scope in which reads may share what the scope has
already established about the remote. The default runs `body`. The GitHub
backend validates its cached tree with a conditional ref read on every call;
inside a pass it serves the snapshot that pass validated, by identity, without
asking again. `commit` and `delete` are outside the bargain and read the ref
regardless.

## The on-disk cache (D3 §3)

`TomStorageCache` keeps what a backend has read where the next process can
find it. It is built over a `TomBundleMedium` of its own — a directory, browser
storage or memory, as the composition root decides — and has two areas:

| Area | Holds | Keyed by | Served |
| --- | --- | --- | --- |
| `blobs/` | file contents | content address (the git blob sha) | without asking: a sha is content |
| `meta/` | tree listings, branch heads, ETags | backend key (`github/<owner>/<repo>/branches/<branch>`) | only as the backend decides |

```dart
final cache = TomStorageCache(
  medium: TomDirectoryBundleMedium(Directory('$dataDirectory/cache')),
  policy: () async => TomCachePolicy(quotaBytes: 1 << 30, cipher: cipher),
);
final github = TomGitHubStorage(tokens: tokens, cache: cache);
```

**What the GitHub backend does with it.** A blob is read from the cache and
written to it on the way past. A snapshot from `meta/` is never served on its
own word: it supplies the ETag for a conditional ref read and the listing for a
ref that names the commit it was taken at, so it saves the tree read and not
the question. A document opened in one process therefore opens in the next with
conditional ref reads that are answered `304` and nothing else —
`requestCounts.requests == requestCounts.notModified`. A save stores the blobs
it uploaded and the listing it landed (write-through). The local filesystem
backend takes no cache: a local file is already where a cached copy of it would
be.

**Offline.** When the backend cannot be reached at all the transport failure is
a `TomUnreachableException`, and a read is answered from what the device
holds: the snapshot from `meta/`, the default branch from `meta/`, the blobs
from `blobs/`. A refusal — a rate limit, a rejected credential — is an answer
and is never papered over with a cached copy. A save attempted offline still
fails at its first upload, as a `TomCommitFailedException` the engine
journals.

**Eviction.** `blobs/` is held under `TomCachePolicy.quotaBytes` by
dropping the least recently used blobs first
(`TomCachePolicy.desktopQuotaBytes` is 1 GiB, `handheldQuotaBytes` 256
MiB). `meta/` is outside the quota and is never evicted. A blob larger than the
whole quota is not stored.

**Encryption (D3 §3.2).** A `.webwork.kdbx` container is cached as the
encrypted bytes it is, under any policy. Everything else is plaintext unless the
policy carries a `TomCacheCipher`, in which case blobs and `meta/` records
are sealed. `TomAesGcmCacheCipher` (in `tom_core_storage`'s `cipher.dart`) is
AES-256-GCM with a random nonce per file; `forDevice(secrets, handle:)` keeps
its key in the secret store — a `TomSecretStore`, which implements the
two-member `TomCacheKeyStore` port — under the handle the desktop host names
(`webwork.cache.key`), minting it on first use.
`adopt(policy)` changes the policy while running, and turning sealing on or off
empties the cache. The baseline protection for an unsealed cache is the
device's own disk encryption (FileVault, LUKS, BitLocker, iOS data protection).

**Disposable.** A missing, torn or undecipherable file is a miss and a failed
write is a write that did not happen — neither reaches the caller. Deleting the
cache, or any file in it, costs a re-read. The D3 §4 commit journal is not in
the cache's medium.

That an ETag kept by one process is honoured for the next is an assumption
about GitHub, so `test/woneprpd26_storage_cache_live_test.dart` executes it
against a real repository: the third launch over one cache opens the document
on requests that are all answered `304`.

The two device settings are `TomDeviceSettings.cacheQuotaBytes` and
`cacheEncryption`; both answer null when the device states nothing.

**Who reaches a blob.** Every blob records the container locators it was read
or written for (`readBlob` / `writeBlob` take an `owner`; the GitHub backend
passes the document's locator), and the index keeps them across restarts.
That is what lets `scrubLocation` remove exactly the blobs reachable **only**
from a forgotten location — see below.

## Forgetting a location (D3 §6)

`TomLocationForgetting` (`tom_core_storage`'s `settings.dart`) removes a storage location and every trace this
device holds for it, keyed by the locators inside it (the path-boundary rule of
`tomLocationCovers`; a `\` continues a Windows path):

| Trace | Removed by |
| --- | --- |
| the `locations` entry | `TomLocationRegistry.forget` |
| per-file key overrides — persisted and session-only | `TomKeyStore.removeOverride`, `TomKeyRegistry.removeKeyFor` (enumerated by `overriddenLocators`) |
| blobs reachable only from it | `TomStorageCache.scrubLocation` — a blob another location still owns stays; one with no recorded owner goes |
| its `meta/` | the same, under `TomStorage.cacheMetaScope` (GitHub: `github/<owner>/<repo>`), kept while another registered location shares the scope |
| its journal entries | `TomCommitJournal.scrubLocation` |

```dart
final forgetting = TomLocationForgetting(
  locations: registry,
  keyStore: keyStore,
  keyRegistries: [documentKeys, collaborationKeys],
  cache: cache,
  journal: journal,
  backends: backends,
);
final traces = await forgetting.survey('github:acme/notes@main/docs');
if (traces.unpushed.isNotEmpty) {
  // Unpushed work: the shell's dialog names traces.unpushedLocators and asks
  // before anything is removed.
}
await forgetting.forget('github:acme/notes@main/docs');
```

It is built **per action** over whatever the root holds then — the key store
lives inside the settings container and arrives late. Nothing stored *at* the
location is touched. The confirmation is the shell's
`runWebworkForgetLocation` (WONEQR36-B6…B13).

## The clipboard auto-clear delay (D3 §6)

The service that copies a protected value — a password, a token, a key — and
clears it again is `tom_basics`' `TomProtectedClipboard`
(`package:tom_basics/utilities.dart`): it places the value through a port
(marked concealed where the binding can), arms one timer, and clears **only
while the clipboard still holds what it placed**. Core owns the delay: the
roaming `preferences` key `clipboardClearSeconds`
(`WebworkRoamingPreferences.clipboardClearAfter`, default 30 s, at least 1),
which the shell asks at every copy. The port's bindings are `tom_host_ui`'s
`TomFlutterClipboardPort` and `TomDesktopClipboardPort`. The D10 password
field's copy is the first consumer; today no other surface copies a protected
value (WONEQR36-B18).

## Sync units and container codecs (D28 §9, D11 §2)

The loop is `tom_core_sync`'s: `TomSyncEngine` (one per unit),
`TomSyncScheduler` (one clock and one batched head read), `TomSyncUnit`,
`TomSyncStatus` and the `TomSyncPolicy` the scheduler reads — which
`WebworkSyncSettings`, the D3 §1.2 `sync` group, implements. What is Webwork's
is its two units, `WebworkDocumentSyncUnit` and `WebworkCollaborationSyncUnit`.

What the D28 loop converges is a **sync unit**, not a document. §9's sentence is
*"each open document (and each collaboration sidecar) is an independent sync
unit… the collaboration file syncs by the **same loop**"*, and the word doing the
work is *same*: a second loop would grow its own state machine, journal,
rate-limit handling and conflict queue, and each of those is a place the two
could drift.

Both units learn about local work the same way and **in the same turn**: the
D2 §8.2 document stream and the D11 store's change stream are each
`broadcast(sync: true)`, and each relay publishes on its own synchronous edits
controller. The sidecar's was the last async link, and the gap it left was
larger than it sounds — measured, `await store.addComment(...)` returned with
the listener not yet run, so an engine read on the next line answered `clean`
for a sidecar that already held an unpushed write. A synchronous broadcast
means a listener runs **inside** somebody's write, so the rule every
subscriber keeps is that nothing re-enters a store mutation; the engine ends
the chain by publishing its status on an *async* controller.

A unit's three jobs — pull, §7.2 merge, CAS commit — are **form-independent**.
Only the bytes are not, so that is the seam:
`WebworkCollaborationContainerCodec` turns a container's bytes into a
`WebworkCollaboration` and back. The plaintext and the encrypted sidecar are
therefore the same unit with a different codec rather than two units, which is
what puts an encrypted folder on the §4 scheduler at all. Before it, the
encrypted form was converged only by `WebworkKdbxAnnotationStore`'s own
compare-and-swap — never broken, but invisible to the scheduler, and a mechanism
the scheduler cannot see never **pulls**: a remote annotation arrived only when
this device happened to write.

`encode` is given the bytes it is replacing, and that is the part worth knowing.
A form may keep per-item history *inside* the container, and the encrypted one
does — D11 §2.2 puts one KDBX entry per bucket precisely so each carries its own
`KdbxEntry.history`. Encoding a fresh container from state alone yields a file
that is byte-correct, decodes to the right annotations, and has silently
discarded every prior version in it. So the unit remembers the bytes at three
points — after a pull, after a CAS re-read, and after its own commit — because
each is a moment at which what the *next* encode must write onto changes. The
plaintext codec ignores the argument, which is why the plaintext path is
unchanged by any of it.

The unit derives its locator from the codec's form, so the two cannot disagree:
a YAML reader handed KDBX bytes reports a parse error about a file the user
believes is fine.

## The batched head read and its waits (D28 §4)

The scheduler reads every open unit's remote head in **one request per
backend**, which is what makes the poll loop affordable. It is also what takes
that read's outcome out of each engine's reach: `needsCycle` is false for a
clean unit whose remote head is unknown, so a *quiet* document never cycles and
never meets a failure the batch met. So the batch reports each of its three
outcomes to every engine it covered, one call per outcome —
`recordHeadsAnswered()`, `recordRateLimit(refusal)`, `recordUnreachable(error)`
— and the answered call retires whichever of the other two is standing, since an
outage has no reset instant of its own. At most one transport verdict stands at
a time; a key-blocked unit is left alone by both halves.

Waits are held **per backend**: a backend inside its wait is neither asked nor
cycled, and every other backend carries on — a local folder does not wait on a
GitHub repository's quota. The timer wakes on the **earliest** wait (or the poll
interval while any backend is answering); `deferredUntil`, which the D28 §8
status line reads, reports the **latest**, so "paused until" never promises a
recovery that has not happened. "Sync now" (`syncAll`) runs through the same
batched pass, differing in exactly three written ways: it ignores `enabled` and
`targets`, it asks a waiting backend, and on a backend that answered it cycles
every unit rather than the ones `needsCycle` selects. A manual pass asks a waiting backend only through a **throttle** (an instant this side chose, short, retired by an answer); through a **quota** or a **block** it asks nothing, exactly as the timer does — decision (b) of woneprpd86 — and the per-document "Sync now" (`syncOne`) runs through the same pass rather than calling the engine, which knows nothing of the wait. The shell's button reads `manualSyncAsks`/`deferralFor` so its state matches its effect. Before it consults `needsCycle` the scheduler **primes** an engine's pending count from the local journal (no request), so a commit journaled by an earlier process is delivered on the first tick instead of never. A unit whose locator no
configured backend handles is skipped by the pass rather than aborting it, and
reports its own failure when it cycles.

**The cursor is opaque, and a trigger carries nothing** (S14, D-D28-2). A head
is compared with the unit's last head for **equality** and nothing else — never
parsed, never ordered — because the same loop must later run over a CalDAV
sync-token or a relay counter as it runs over a GitHub object sha today; a
suite drives the engine over non-numeric heads whose lexical order goes down as
often as up, and scans the sync sources for a parse or a `compareTo`.
`syncNow()` — the "Sync now" button and anything a webhook would call — takes
**no arguments at all**: the cycle reads the head and the container itself, so
a trigger only starts a cycle. The scheduler's batched read reaches a cycle
through its own entry, `syncPolled(head)`, which is the poll's own answer and
is compared the same way. The timer's cadence — the configured `pollInterval`,
and the configured backoff when a backend refuses — is asserted on a fake clock
(`woneqr54_d28_sync_residuals_test.dart`).

**How long a backend waits is a setting.** When GitHub states no instant, the
wait comes from `TomBackoffPolicy` — a throttle fallback, a block fallback
and a percentage spread — carried by the `sync` group's `backoff` mapping and
handed to every backend by the scheduler through `TomStorage.adoptBackoff`,
a no-op for a backend that never chooses a wait. A refusal that states no
instant still reads as a wait, until the next poll. `TomGitHubStorage`
reads time through an injected `clock`, so these waits are asserted as exact
instants rather than tolerance windows.

**What the waits are for was measured** by the opt-in live suite
`woneprpc126_secondary_limit_live_test.dart` (`TOM_EARN_SECONDARY_LIMIT=1`).
A content-creation **block** refuses issue and comment writes and **not**
git-data writes, so the sync loop cannot meet one from its own traffic. What it
can meet is GitHub's points **throttle**, which ~900 conditional head reads earn
without spending primary quota. Both cleared in roughly 70–113 s for a client
that stopped at the first refusal.

**A tick is one pass.** The scheduler wraps each tick's head read and cycles in
`withinPass` on every backend taking part, so a branch is asked for its ref
once per tick however many documents the tick converges.

**The GitHub backend reports its cache.** Given a `diagnostics` sink it logs
`github.snapshot.evicted` at debug for every snapshot the
`maxCachedTreeEntries` budget drops, and `github.snapshot.thrash` at warn when
an evicted branch is read again within `thrashWindow` — the sign that the
budget is below the working set. The budget does not adapt to either.

**And it reports a ref answer that is behind its own write.** Within
`refReplicaWindow` of a write, an answer naming a commit this client wrote
past is refused, and logged as `github.ref.behind-refused` at info. Past the
window the same answer is believed, and logged as `github.ref.behind-believed`
at warn: a replica that lagged longer than the window, or a force-push back
onto that commit. The storage cannot tell which and says what it saw —
`branch`, `ref`, `head`, `ageMs`, `windowMs`. The record of a write is kept
for `refLagWatch` after its window so that this can be said, decides nothing
in that time, and is retired by the first read that meets it.

## Scripting and diagnostics ports (D32, D3 §7)

Core owns the **scripting contract** and none of its implementation: the D32
§4.1 `ScriptHost` port, the DOM and its command stream, the §4.3 permission
model (`ScriptProfile`, `ScriptPermissions`, the narrowing-only
`webworkResolveScriptPermissions`) and the §7.6 `ScriptRunRecord`. All of it describes
what a run *is*; the D4rt implementation lives in `tom_webwork_scripts`, which is
the only package in the product that may name an interpreter.

Its one piece of prose, `webworkDocumentNarrowingSummary`, is a free function
here rather than a string in a widget, so the resolver and the D33 §5.4 result
panel word a narrowing identically — and so the framing-vocabulary seam has one
place to guard. That seam bans describing a preference as *restricting*,
*containing*, *confining* or *sandboxing* a script, because it does none of
those (D-D32-5): a resolved permission set is a bridge-registration set plus two
flags and a deadline, and a script under any of them still reaches `dart:io`,
which the D4rt host grants to every interpreter it builds.
The audit strips comments (so design notes may quote the words they forbid), is
scoped by discovery to scripting surfaces rather than product-wide, and carries
two anti-vacuity guards — a word ban is satisfied perfectly by a scope that
found no files, and more perfectly still by a panel that says nothing at all.

**What a run prints** is `tom_basics`' bounded output transcript —
`TomOutputLine`, the two-member `TomOutputStream` and `TomOutputTranscript`
(D33 §5.4) — which core's port carries on `WebworkScriptResult` and in
`WebworkScriptRun.onOutput`. A list of tagged lines rather than two buffers,
because interleaving reconstructed from two sequences is a guess about which
write came first and the order is the whole point; bounded because a runaway
loop that prints is both the case a transcript must not turn into an
out-of-memory *and* the commonest reason somebody is reading one, so the cap is
a fact the reader is told rather than a silent truncation. It rides on the
result and deliberately not on `ScriptRunRecord`: the record is what the D3 §7
log is written from, and §7.1 logs locators and never contents.

Core also declares **where a run failed** — `WebworkScriptError` and
`WebworkScriptFrame` (D33 §5.4). A parse failure's frames are the syntactic
analyzer's exact offsets; a runtime failure's are the interpreter's own call
stack (`D4rt.lastErrorTrace`, one frame per interpreted call in the program
that was run). Neither is ever read out of the message, and a failure whose
producer stated nothing degrades to the message by having nothing to show
rather than by a check. `line` is **derived** from the first frame rather than
stored beside it, because two answers to one question is how a panel comes to
show one position and jump to another.

What the **log** may carry is narrower than what the panel shows.
`tom_d4rt` embeds the entire program in a parse failure's message, so a script
that would not parse logged itself; `logMessage` is the message's first line —
the bounded part of prose from a producer this package does not control —
and it is what `toDiagnostics` emits, beside the frames and the failure kind.
A frame's `member` is on the frame and deliberately absent from its log form,
for the same reason: a line number is a coordinate, a function name is a
fragment of the program.

Beneath it sits the **D3 §7 diagnostics port**, which core depends on rather
than defines: `tom_basics`' `package:tom_basics/diagnostics.dart`, an entry
point that imports nothing (the `tom_basics` barrel reaches `http`, so S26 bans
it here). `TomDiagnostics` has the
four §7.1 levels, and `TomDiagnosticEvent` carrying a UTC timestamp, a
dotted operation name and a **structured** field map — structured rather than
pre-formatted, because §7.1 makes redaction structural and a string that has
already interpolated its arguments can no longer tell a locator from a password.
Two sinks need no platform: `TomNullDiagnostics`, a const discard that is the *default*
rather than a nullable field (so no build carries a null check at a log site,
and forgetting to bind a sink cannot change what a program does), and a bounded
oldest-out `TomInMemoryDiagnostics` ring, since a diagnostics sink that grows
without limit is a memory leak wearing a useful name. `webworkLogScriptRun` is
the one script-run emitter: its level follows the *outcome* and never the
narrowing, and it carries a `sourceHash` rather than the program, so a run stays
identifiable in a log that can still be attached to a bug report.

The §7.1 **rolling device-local file** is the third sink,
`TomFileDiagnostics`, in `package:tom_basics/diagnostics_io.dart` because it
needs `dart:io` and the default barrel must still link under dart2js. Four
things about it are decisions rather than plumbing. It writes **one JSON object
per line** from the event's own map, so the payload is still data when it
reaches the file — and a value that is not JSON-shaped is written as
`<non-JSON TypeName>` rather than through `toString()`, which keeps the finding
and leaks nothing a token's `toString()` would. The ceiling is checked **before**
the append, so it is a ceiling rather than a line the file crosses and retreats
from. Rotation **never renames onto an existing file**, on any platform: POSIX
would replace the target and Windows refuses, so the sink holds itself to the
Windows rule and the order that satisfies it is checked where the suite runs.
A refused write **stops** the sink and keeps the reason (`failure`): it
cannot tell a transient fault from a full disk, and retrying per line turns the
second into a stall on every operation that logs. And its `path` is settable,
because §7.1 puts the location in *device* settings and those are read after the
first frame — so a root builds the sink at its own default and repoints it if
the device states another. `TomDeviceSettings.diagnosticsLogPath` is that
key. `minimumLevel` is settable for the same reason and lives beside it as
`diagnosticsLogLevel`: `info` unless the device states otherwise, so `debug` —
excluded by default, since a debug line is written for somebody who is looking
— is one device setting away rather than a rebuild. A value that names no level
states nothing.

Beside the event sits `TomDiagnosticNotice`, for a finding that has to be
**both shown and logged**. Some findings are addressed to a person as well as to
a log — the D11 §4.1 both-present case is the first — and a person needs a
sentence. Handing the sink that sentence would defeat the structural-redaction
rule; producing it somewhere else would let the two halves drift until the log
says one thing and the snack bar another. So one producer emits both at once: a
field map the sink keeps and a message the user reads, with callers branching on
`operation` or `fields` and never on the rendered text. That is why
`WebworkCollaborationDiscovery.warnings` is a list of findings rather than a
list of strings — its payload says *which* file lost, which is exactly the fact
a UI needs and a sentence cannot be asked for.

### What the log records

Every operation name any `tom_webwork_*` package logs under, and nothing else —
`test/woneprpd147_operation_catalogue_test.dart` reads the producers in every
package's `lib/` and fails when this table and they disagree in either
direction. An ordinary session reads top to bottom as `document.key.required`,
`document.open`, `document.save`, `sync.cycle`; a report of "it did not save"
or "it stopped syncing" is a `document.save.failed`, a `sync.cycle` whose
`outcome` is not `synced`, or a `sync.heads.*` line naming the document.

Two rules hold at every producer. **Locators and classes, never contents**: a
line names a document by locator and a section by UUID, and an error by its
type — not a headline, a body, an undo label (which is the user's words), a
password field or a key. A failure enters as its type and whatever it says
about itself structurally — `tomFailureFields`, over the
`TomStructuredFailure` a failure implements to report an HTTP status, an
operation or a locator — and **never as its text**, which a producer outside
this codebase wrote and which can quote the file it failed on. And the field
map is **data**: nothing is interpolated into a sentence on the way in.

| Operation | Level | Logged by | When, and what it carries |
| --- | --- | --- | --- |
| `document.open` | info | `WebworkDocumentStore` | A document was opened: `locator`, `format`, `head`, `sections` (a count) |
| `document.create` | info | `WebworkDocumentStore` | A new document landed: as `document.save` |
| `document.save` | info; warn with conflicts | `WebworkDocumentStore` | A save landed — the shell's, the Forge adapter's or a sync push: `locator`, `version`, `head`, `attempts`, `warnings` and `conflicts` (counts), `conflictSections` (UUIDs, D1 §8.4) |
| `document.convert` | info | `WebworkDocumentStore` | A Save as landed (D4 §4.4): `locator` (the source), `target`, `format`, `repackaged`, `version`, `head`, `warnings` (count) |
| `document.key.required` | info | `WebworkDocumentStore` | A KDBX container needed a key this device did not hold, so the P8 prompt follows: `locator`, `step` |
| `document.open.failed`, `document.create.failed`, `document.save.failed`, `document.convert.failed` | warn when retryable, else error | the shell's storage step | The backend refused: `locator`, `step`, `error`, `cause` (for a commit that did not land), `retryable`, `kind` and `retryAfterMs` for a rate limit |
| `document.opened.incomplete` | info | the shell | A document opened with sections it could not resolve: `locator`, `sections` |
| `document.part.unreadable` | warn | the shell | A document opened with parts that could not be read (D33 §2.5), on every open: `locator`, `parts` (each a `section` id and a `line`) |
| `workspace.restore.skipped` | warn | the shell's start-up restore | A document the stored D4 §2.2 arrangement names was not reopened — it needed a key or a token, which a restore never prompts for, or it could not be opened: `locator` |
| `document.reverse` | error | the undo stack | An undo or redo the document refused: `error` |
| `sync.cycle` | debug when nothing moved; info; warn when refused or conflicted | `TomSyncEngine` | One D28 cycle: `locator`, `outcome` (`synced`, `journaled`, `unqueued` — offline and the journal refused it too, `rate-limited`, `unreachable`, `contended`, `key-required`, `failed`), `pulled`, `pushed`, `journalDrained`, `conflicts`, `pending`, `error`, `kind`, `until` |
| `sync.heads.refused` | warn | `TomSyncScheduler` | A backend refused the batched head read for quota: `backend`, `locators`, `kind`, `until` |
| `sync.heads.unreachable` | warn | `TomSyncScheduler` | A backend could not be reached for the batched head read: `backend`, `locators`, `error` |
| `sync.journal.unreadable` | warn | `TomSyncScheduler` | The D3 §4 journal could not be read before a cycle: `locator`, `error` |
| `annotation.deliver` | error | the annotation panel | An annotation write applied here and not delivered: `scope`, `section`, `error` |
| `annotation.reverse` | error | the undo stack | An annotation reversal the store refused: `scope`, `section`, `error` |
| `annotation.follow` | error | the extract and inline flows | A store write refused while annotations followed moved content (D5 §1.1); the operation stands: `scope`, `section`, `error` |
| `annotation.paused` | warn | the GitHub Issues store | GitHub refused an annotation write with a rate limit, and the store holds its writes until `until`: `repository`, `scope`, `section`, `kind` (`quota`, `throttle`, `blocked`), `until` |
| `annotation.marker-index.incomplete` | warn | the GitHub Issues store | The marker enumeration could not vouch for completeness: `repository`, `scope`, `cause`, `reportedTotal`, `known` |
| `collaboration.discover` | warn | D11 §4.1 discovery | Both collaboration files present: `folder`, `using`, `ignored`, `present` |
| `collaboration.open.failed` | error | the annotation controller | A folder's store could not be opened: `folder`, `error` (its type), and what the failure reports structurally (e.g. `status`, `operation`, `section`, `locator`, `requested`, `cause`) |
| `collaboration.convert`, `collaboration.convert.failed` | info, error | the annotation controller | A D11 §4.2 form conversion: `folder`, `from`, `to`, and on failure the failure's structural fields as for `collaboration.open.failed` |
| `collaboration.probe.failed` | warn | the annotation controller | A D11 §5 source probe could not ask a backend: `folder`, `backend`, and the failure's structural fields |
| `collaboration.migrate.failed` | error | the backend migration panel | A §5 copy or retirement failed: `folder`, `step`, and the failure's structural fields |
| `cache.blob.evicted` | debug | `TomStorageCache` | Blobs evicted under the quota: `evicted`, `heldBytes`, `quotaBytes` |
| `cache.blob.write-failed`, `cache.meta.write-failed`, `cache.index.write-failed` | warn | `TomStorageCache` | A cache write was dropped (the cache is disposable): `error` |
| `cache.scrub.list-failed` | warn | `TomStorageCache` | A D3 §6 forget could not list `meta/`, so its records stayed (the blobs were scrubbed): `error` |
| `cache.key.unavailable` | warn | the desktop root | The cache cipher key could not be read: `error` |
| `github.snapshot.evicted`, `github.snapshot.thrash`, `github.snapshot.served-offline` | debug, warn, info | `TomGitHubStorage` | The tree-snapshot cache: `branch`, `entries`, `goneForMs`, `error` |
| `github.ref.behind-refused`, `github.ref.behind-believed` | info, warn | `TomGitHubStorage` | A ref answer older than this client's own write, refused inside the replica window or believed past it: `branch`, `ref`, `head`, `ageMs`, `windowMs` |
| `script.run` | by outcome | `webworkLogScriptRun` | A script run: the D32 §7.6 record, a `sourceHash` and never the program |
| `script.run.refused` | info | the script controller | Run was refused: `documentLocator`, `sectionId`, `reason` |
| `script.editor.unavailable` | warn | both roots | D33 §3's editor was not supplied: `reason` |
| `ai.request.failed` | warn, error | the AI controller | A D13 request failed: `task`, `transport`, `kind`, `message` (the transport's own, safe to show), or `error` |
| `ai.request.cancelled` | info | the AI controller | A D13 request was cancelled before it ended — its dialog was closed: `task` |
| `ai.request.refused` | info | the AI controller | A D13 request was refused because its session already had a run (§12.1): `task`, `session` |
| `ai.run.started`, `ai.run.ended` | info | the AI session manager (`tom_core_agentic`'s `agent_sdk.dart`) | A run's lifecycle in its session (§12.7 rule 4), never its text: `session`, `run`, and `task` and `transport` at the start, `outcome`, `toolCalls` and `durationMs` at the end |
| `ai.session.failed` | warn | the AI session manager | A session's isolate stopped or failed without being asked to (§12.4): `session`, `reason` |
| `ai.trail.write_failed` | warn | `LlmTrailFileWriter` (`tom_llm`), through `webworkTrailLog` | A session's trail file could not be written (D13 §12.6), once per episode — the trail carries on in memory: `path`, `error` (its type) |
| `ai.unavailable` | warn | the AI controller | The §8 gate closed: `reason` |
| `ai.transport.unmapped` | debug | the AI session manager | A far end sent a message type D13 §12.3 does not map, logged once per run by its type alone: `transport`, `type` |
| `ai.node.resolved` | info / warn | the desktop root | The Node search the standalone transport runs on finished (woneqrb4): `executable` and `version` (null when none at or above the floor was found — then warn), `setting` (`ai.nodePath`, when set), `path` (the entries searched), `looked` (every place and its outcome), `report` (the gate's sentence fragment) |
| `settings.container.locked`, `settings.container.unreadable` | warn | the desktop root; `unreadable` also the browser root, when IndexedDB cannot be asked whether the container exists | The D3 §1.4 settings container would not open: `locator`, `reason` (the browser root: `error`, the failure's type) |
| `settings.container.newer-version` | warn | the desktop root | The settings container was written by a newer major layout and is refused (D3 §7.2): `locator`, `found`, `supported` |
| `settings.group.unreadable` | warn | the desktop root | One settings group could not be read: `group`, `reason` |
| `settings.write.locked`, `settings.write.unreadable` | warn | the desktop root | A settings write was refused: `locator`, `action`, `reason` |
| `settings.container.reset` | warn | the desktop root | A locked settings container was replaced with fresh settings, confirmed in the Settings area: `locator`, `backup` when the old file was kept |
| `settings.passphrase.required` | info | the browser root | A returning session found its settings container in IndexedDB and was told once that it is locked until the passphrase is typed (D3 §1.4 kpass2): `locator` |
| `settings.passphrase.refused` | info | the browser root, through `tom_webwork_desktop`'s `WebworkAppSettings.unlockWithPassphrase` | A typed passphrase did not open the settings container and was withdrawn: `locator` — never the passphrase |
| `settings.key.unavailable` | warn | the desktop root | The D3 §1.4 secret store could not be asked, so the session runs on in-memory settings until the Settings area's "Try again" finds it answering (woneqrb9): `locator`, `step` (`read` / `write`), `error` (the failure's type), `code` (the platform's, when it gave one) — never the secret, and never the store's message |
| `token.session` | info | the standalone root | A credential the process was launched with (`WEBWORK_GITHUB_TOKEN`, woneqrb8) is held for the session and never written: `host`, `source` (`environment`) |
| `launch.open`, `launch.open.failed` | info, warn | the standalone root | A document named on the command line was opened at launch, or was not — a key or token it would have had to prompt for, or a storage failure — and the reason was said (woneqrb8): `locator` |

## Settings (D3 §1)

The two D3 §1.1 scopes both live here. **Device settings** are a plain
`device.webwork.yaml` written through the same `TomStorage` port everything
else uses — never synced, never encrypted, and holding no secret. **User
settings** are `settings.webwork.kdbx`, a storage location like any document,
reached through `TomKdbxSettingsContainer` + `TomKdbxSettingsStore`.

**The two scopes hold disjoint keys.** Every key belongs to exactly one scope —
whether it describes the machine or the person — so there is no layered
resolver: a key is read from its own scope or is the built-in default. A
per-device variant of a user setting is a separate device key with its own
name. `test/woneqr36_clipboard_and_scopes_test.dart` (WONEQR36-B19) reads both
scopes' keys from the sources and fails on any overlap.
`appearanceThemeMode` is that shape: this device's theme, read in place of the
roaming `preferences.themeMode` while it is stated. `layoutKeys` names the four
keys the shell writes as it is arranged, and `clearLayout()` removes them (D4
§5's layout reset).

**The device file has one writer queue.** The file is `tom_core_storage`'s
`TomDeviceSettings`, with Webwork's own keys added by the `WebworkDeviceKeys`
extension; `TomDeviceSettings.save` is
serialized on the object, like the settings container's writer: each save
commits the values as they are when its turn comes, over the head the previous
save produced, so the layout, the cache, the log and the formula backend never
refuse each other's writes; a refused write reaches its own caller and does not
stall the queue. Hold **one object per file** — the queue is on the object.
`test/woneqr41_device_writes_test.dart`.

A held credential is listed as a `TomTokenListing` (host and account, no
secret): `TomInMemoryTokenSource.listings`, `TomKdbxTokenStore.listings`.

**A credential never reaches a surface (S15).** The `tokens`, `keys` and
`locations` groups hand a secret out only through `tokenFor`, `.secret`, the key
store's `load…` methods and `TomKeyMaterial`'s fields; a location carries no
`Password` of its own. `test/woneqr58_credential_isolation_test.dart` puts a
sentinel secret in all three groups and finds it in nothing a settings surface,
a log line or a document is built from (listings, locators, locations, every
group fragment, a token's and its failures' strings, the diagnostic field map),
refuses every credential group as a document preference, and walks the shell,
the AI context, the agent tools, diagnostics and the document writers for any of
those accessors — so a surface that wanted to show a secret would first have to
name one.

**The §1.2 group table is an open registry (seam S23), and the store is not
where it lives.** The store offers three things and nothing else: access to a
group, access to an entry within it, and the sole-entry `webwork.content`
fragment accessor that the YAML-shaped groups are built on. It contains no group
enum, no group-name literal and no per-group `switch` — a fact
`test/woneprpb31_settings_groups_test.dart` asserts against the store's own
source (B31-25..27), because an invariant of this kind is worth exactly as much
as its check.

Each group is therefore a **consumer** that names itself, and the shipped
ones fall into three shapes, which is what makes the seam a real test rather
than a restatement:

| Group | Shape | Binding |
| --- | --- | --- |
| `tokens` | per-host entries, keyed by Title | `TomKdbxTokenStore` |
| `keys` | per-scope protected values + per-file entries keyed by URL | `TomKdbxKeyStore` |
| `identity` | one entry, mapped onto `Title` / `UserName` | `TomKdbxIdentityStore` |
| `locations` | per-location entries, keyed by URL | `TomKdbxLocationStore`, behind `TomLocationRegistry` |
| `preferences` | one-entry `webwork.content` YAML fragment (`themeMode`, `defaultCategories`, `tocGenerators`, `clipboardClearSeconds`) | `WebworkRoamingPreferences` |
| `scripting` / `collaboration` / `sync` / `ai` / `publishing` | one-entry `webwork.content` YAML fragments | the D32 / D11 / D28 / D13 / D29 settings types |

The `publishing` group (`WebworkPublishingSettings`, D29 §9.3) carries one
key, `embedHosts`: the whole iframe host allowlist for a `web_embed`, replacing
`webworkDefaultEmbedHosts` rather than adding to it. Exact lower-case host
names; a wildcard, scheme, port or path is refused on decode. No settings UI in
wave 1, and no reader: wave 1 renders sanitize against the default list, and the
wave-4 publish and authoring flow is the first surface to read the group.

The `ai` group (`WebworkAiSettings`) carries the D13 §9 keys: `hostedWorkspace`
(the workspace pin), `enabled` (the master switch, default on), `folderEnabled`
(per-location rules, longest prefix on a path boundary), `semanticSearch`
(the §6 switch, default off) and `nodePath` (the Node.js the standalone AI
server runs on; absent for "discover one" — `tom_llm`'s `llmDiscoverNode`, the search
over `PATH`, nvm, Homebrew and `/usr/local` that takes the first Node at or
above `llmRequiredNodeMajorVersion`, is in the default barrel behind the
`LlmNodeHost` port, and `LlmProcessNodeHost` /
`llmNodeResolverFor` are the `dart:io` half behind `tom_webwork_io.dart`;
woneqrb4). `semanticSearch` is inert in wave 1 — no wave-1
provider can embed, and the shell ANDs the setting with the provider's
`canEmbed` — and is in the group so the first provider that can embed needs no
settings migration. Only non-default values are written. A provider's
`LlmCapabilities.canUseTools` is false unless it claims it (D13 §2.1).

`WebworkSettingsGroups` is the reader-facing registry — a list of groups has to
exist somewhere, and the seam's claim is only that the *store* is not that
place. The two URL-keyed consumers are where the seam could have broken:
`requireEntryByTitle` is the wrong primitive for them, and the tempting fix is a
URL-keyed creator on the store. Each instead builds its entry from the store's
already-generic surface, so adding all four groups cost **zero** edits to
`kdbx_settings_store.dart`.

**The §1.4 bootstrap** answers how a device comes to hold a key for a container
that holds all the other keys. Exactly one secret per device: 32 minted random
bytes in the platform secret store (`TomSecretStore`), with only its
*handle* in the plaintext device file. Minting, storing and recording are
`tom_core_storage`'s `TomSettingsKeyBootstrap`, which knows no container
format; `TomKdbxSettingsBootstrap` adds the KDBX half — the key registered with
the key provider and the container returned. The key is **minted, not chosen** — a
first-launch passphrase prompt for a file the user has not heard of teaches them
to type one without reading — and losing it loses only the settings, because
documents carry their own P8 keys. `ensure()` is idempotent and writes the
device file only when the handle changed, so a wiped keychain re-mints the
secret without orphaning a handle a restored keychain might have brought back.

A secret store that cannot be *asked* — a locked or denied keychain, a missing entitlement, a channel that errored — is a different situation from a miss, which the bootstrap handles by minting. The bootstrap raises it as `TomSecretStoreException`, naming the call that failed (`TomSecretStoreStep.read` / `.write`) and carrying the store's own exception as `cause`, so a host can tell it from a container that would not open without this package naming any platform's exception type. The desktop hosts absorb it as a settings state (`keyUnavailable`) and log its type and code (`tom_core_storage`'s SETTINGS-BOOT-4…6, and WONEQRB9-4 here).

The **P8 key port** (`TomKeyMaterial`, `TomKeyStore`,
`TomKeyRegistry`) is `tom_core_storage`'s, outside the shell for the same reason:
the `keys` group is read by things with no widget tree — the bootstrap runs
before any UI exists, and a sync loop opens a container with no prompt
available. It is in the **default** entry point and names no KDBX type: keys
are stated as material, and turning material into `Credentials` is an extension
behind `tom_webwork_kdbx.dart`. `TomKeyRegistry` is what the shell's key
controller drives; `TomKdbxKeyProvider` is its KDBX binding, which opens
containers, and `TomMemoryKeyRegistry` the binding for a build with no KDBX
codec, which holds keys and opens nothing. Which one a build has is a
composition-root decision, so a root that registers no KDBX codec does not
link the KDBX layer, and the shell never does; `wonecodeprpd7_key_port_test.dart`
walks the shell's and the content packages' import closures across packages to
keep it so, and the two roots', which both register the codec, as its control. `TomKeyMaterial` keeps `isEmpty` and
`isResolvable` apart because a `keys` entry stores a key file's *locator*, never
its bytes (§1.3), so material read back from settings routinely names a file it
has not opened; that is what lets a start-up skip such an entry rather than
throw on it.

## The formula engine and its binding to sections (D7, D34)

The formula engine is the shared `tom_formula` package: the grammar and its
printer (`formulaSource`), the D7 §3.1 catalog and the operators as **one
function library** (`formulaCatalog`, a map of named functions rather than a
`switch`, so the evaluator, a script's `formula` namespace and the D4rt
backend's lowered expressions reach the same objects — seam S28), the sealed
`FormulaValue` of D34 §5.3 with the D7 §4.3 tokens written once on
`FormulaErrorCode`, the recalculation scheduler `SheetEngine` with its one
Tarjan pass per recalculation, the D34 lowering (`lowerFormula`, memoised in
`formulaLowering`, never stored) and the `FormulaEvaluationBackend` port with
`NativeFormulaBackend`. Its README describes them. Core names no interpreter —
the second backend, `D4rtFormulaBackend`, lives in `tom_webwork_scripts` (S29),
and a composition root chooses the process's backend with `useFormulaBackend`.

What core owns is the **sheet** and how a section's formulas reach other
sections:

- **The body.** `WebworkSheet` holds the columns, the D7 §1.1 `rows:`
  overrides and the cells, which are `tom_formula`'s `FormulaCell` keyed by
  `CellAddress`. A §5.3 `$ref` cell is an **embedded** cell whose payload is the
  `WebworkRef` it names, read back through the `ref` extension; the engine never
  looks inside it, so a section cell reads `#VALUE!` as a scalar and is skipped
  by an aggregate (D7 §4.4). `webworkSheetCellFromMap` and
  `webworkSheetCellToMap` are the §5.3 cell mapping; the `WebworkSheetCodec`
  reads and writes the whole body and refuses a `columns` list whose keys are
  not their positions' letters (§1.1) with a `WebworkFormatException` naming the
  section. A sheet's search text (`webworkSectionPlainText`) is the §7
  projection: literal values and formula sources, row-major and tab-separated.
- **References.** `WebworkSheetReferences` is core's `FormulaReferenceResolver`:
  a D7 §2.3 reference (`='#<uuid>'!B2`) is a D1 §4 unified reference, resolved
  from the document holding the formula — a locator is relative to that
  document, format spec §4.1 — through a `WebworkDocumentResolver`, and it names
  a `spreadsheet` section whose cells the codec reads; a reference into a
  section that is not a spreadsheet, or into a document the resolver does not
  hold, is `#REF!` throughout. An internal reference to the sheet's own section
  is a local one. The engine indexes a formula's reads of other sheets by
  section id (`FormulaCellKey`), so an edit in a section finds its readers
  however each spelled the reference. `webworkSheetEngine(section)` builds the
  engine over a section's body with those references; given the body already
  read, it computes over that body's cells, so an edit through the engine is in
  the body an editor then stores.
- **Across sheets.** `WebworkSheetEngines` (`lib/src/formula/sheet_engines.dart`)
  holds one engine per `spreadsheet` section of every document it `follow`s,
  fed by each document's D2 §8.2 stream: when a sheet's body changes, its
  engine is brought in line (`SheetEngine.synchronize` — nothing to apply when
  the edit was made through the engine, as the grid makes it) and every other
  engine recalculates the cells that read a changed one, and on down the chain,
  across documents through the resolver it was given. `recalculated` reports
  what changed in which sheet, and `sheetFor` hands out the body an engine
  computes over. It is in core so a headless caller recalculates as the editor
  does; the shell owns one and feeds it its open documents.
- **Scripts.** A script's `formula.sheet(ref)` resolves through a
  `FormulaNamespace` whose references are `WebworkSheetReferences` over the
  run's document and the run's resolver (`WebworkDom.resolver`: the document
  under its own locator plus what the owner lends). A document the resolver does
  not hold is `#REF!` throughout — inside a worker that is every other open
  document, since the owner lends none across the isolate.

The D34 §4.4 conformance corpus and the §4.5 benchmark are `tom_formula`'s
(`package:tom_formula/testing.dart`); `tom_webwork_scripts` runs the corpus
through both backends.

## Row and column operations (D7 §6)

`lib/src/ops/sheet_structure.dart`. A `WebworkSheetShift` is one insert or
delete of rows or columns at a **0-based** index, and it moves everything that
names a cell by address:

- the sheet's cells, its column definitions (re-lettered, widths travel with
  their columns) and its `rows:` heights;
- every reference to a moved cell — `$`-absolute ones too, since `$` governs
  copy and fill and not structure; the markers are kept. A reference to a
  deleted cell becomes the `#REF!` literal, which the formula grammar reads
  back. A range keeps what survives of it, and is `#REF!` only when nothing
  does;
- the annotation anchors (D7 §7): an anchor on a deleted cell is made
  section-level rather than left naming whatever moved into its address.

The halves live where their stores are. `webworkRestructureSheet` writes the
sheet and every sheet **of the same document** that reads it, as one D2 §2.3
group — this is what a script run performs. `webworkRewriteForeignSheetReferences`
rewrites readers in **other documents** with their inverses *captured*, and
`WebworkUndoStack.recordForeign` joins them to the history of the document the
gesture was made in, so a reading document gains no entry of its own.
`webworkReanchorSheetAnnotations` moves the anchors as D11 §3.5 edits. The
shell's `runWebworkSheetShift` puts all three into one Undo. Sheets that are
not loaded are not rewritten — the documented D7 §6 limitation.

## The scripting DOM's typed content views

`WebworkDom` gives a script the structural handles — document, section, child
list, child slot. The D32 §2.4 **content views** give it the body: one per
section type, reached as `section.view`.

A view is a *typed projection of the same `content` map*, not a second model. It
parses through the type's registered codec and every write re-serializes through
that same codec and lands as one `updateContent` — the command the structural
DOM already has. No view adds a command kind, reaches a store, or touches a
section field, so seam S27 holds by construction rather than by review. The
inverse of any view operation is the previous body, which the mutation API
already computes, so a script's tenth todo tick reverses exactly like its first.

The dispatch is **total over `WebworkSectionType.values`** and asserted on every
run, for the reason the §5.2 search extractors and the §7 print projections are:
a type absent from the table answers with *nothing*, which reads exactly like a
body that has nothing in it.

Three of the surfaces are deliberately narrower than D32 §2.4's table, and each
says why at its declaration:

- **`WebworkTextContentView` carries no `EditorState`.** §2.5 specifies one;
  `appflowy_editor` is Flutter-only and a run executes in a plain-Dart worker
  isolate, so there is no arrangement in which a script holds a live editor.
  What it gets instead is the stored block list — `serialized`, `lines`, `text`
  and `blocks` for reading; `appendParagraph`, `insertBlock`, `setBlockText`,
  `removeBlock` and `embedSection` for writing. `setBlockText` is there because
  a block id is the D2 §4.1 annotation anchor: retexting a paragraph by
  removing and re-inserting it mints a new id and orphans every comment on it,
  silently.

  Reads go through **one walk of the body** — `WebworkRichTextCodec.project` —
  with two emitters over its IR: the reader's (`plainTextLines`, keeping `#`
  and `**`, which print and export render from) and the words'
  (`textLines`, which the D2 §5.2 index and a script read). There were three
  hand-written flatteners before this and they disagreed; the search one joined
  delta *runs* with a space, so the two runs of one sentence were indexed with a
  double space inside.
  `text` is the section's **own** words — an embed block has none, which is
  also how the index counts them. `expandedLines` / `expandedText` are the
  section as a reader sees it, embeds expanded in place, read through
  `webworkRenderText` (a fourth §8 entry point, so the DOM never walks); a
  reference that cannot be expanded is a marker line naming it, not a gap.
- **`WebworkSheetContentView`'s row and column members are one command each.**
  `insertRow`/`deleteRow`/`insertColumn`/`deleteColumn` emit a single
  `restructureSheet` command, whose replay runs `webworkRestructureSheet` — the
  whole D7 §6 rewrite of the run's document — on the replica and on the owner
  alike. What a run cannot reach (sheets in other open documents, the
  annotation anchors) it reports in `WebworkScriptResult.sheetShifts`, for the
  owner to follow inside the same Undo.
- **`WebworkPasswordContentView` reports names, never values** — and inside a
  run reports none, because the snapshot withholds a password body entirely.
  Its `plainText` is the Title (D32 §2.4). The section handle's own `content`
  and `rawSection` withhold the body too, on every DOM, scoped or not, so a
  host-side DOM over a loaded document shows no more than a run does.
- **`WebworkTextContentView.insertBlock` takes only the closed D6 §2.2 set**
  (S20). A name outside `WebworkBlockType`, or a block D6 reserves for a later
  wave, is refused and the run fails.

The family is named `Webwork<Type>ContentView` because the short form is the
natural name for a *widget* and the content-type packages own that space.

## The scripting DOM's structural surface (D32 §2.1–§2.3)

**`WebworkDom` is the entry point.** `currentDocument` is the document the DOM
was built over; `documents`, `document(locator, {openIfNeeded})` and `parseRef`
reach past it. Everything past it is **lent by the DOM's owner** through a
`WebworkDomContext` — where the document is open, which others are, a route to
an open one (`documentAt`), an opener for one that is not (`open`), a save, and
the resolved `allowSave`. Every member defaults to "this owner lends nothing",
and the refusals are deliberate rather than nulls: a document the owner lists
as open and lends no route to, or an `openIfNeeded` with no opener bound, is a
`WebworkDomException`, because null means "does not resolve" and nobody checked
that. A script run's context lends no other document at all (the owner is
across the isolate boundary and the DOM is synchronous), so a run reaches its
own document only.

**`save()` goes through the owner.** `WebworkDocumentHandle.save()` refuses
unless the context says `allowSave` *and* a save is bound, and otherwise calls
the owner's save with the document's locator. Inside a run that save is a
`WebworkDomCommandKind.save` command: not a mutation (its replay is a no-op, no
sink counts it against the budget), recorded by the owner's
`WebworkLocalDomSink.saveRequested`, and performed by the host **after** the
run has kept its writes. The scope-bound proxy's sink refuses it outright.

**A section handle is an address.** It holds the document, the section id and
the `path` (a `WebworkTreePath`) it was reached by, and resolves the section on
every access — so it is live, it caches nothing, and once the section is
deleted every accessor, read or write, throws `StateError`; an undo that
restores the section makes the handle good again. `parent`, `path` and
`effectiveCategories` belong to the handle, not the section: a section held by
two parents answers `effectiveCategories` per path, through
`WebworkCategoryResolver.effectiveForPath`. `section(uuid)`, `sections` and
`find` hand out handles on the **primary path** — the first one a depth-first,
pre-order walk from the root reaches, the choice D2 §5.1 makes. `contentAs<T>()`
is the typed view as `T`, or an `ArgumentError`.

**`find(match, {sort})` is in D8 §5.3 order.** No sort is source order — tree
order, orphans after by id. `sort` is a list of §5.3 keys applied in turn, with
unset last whatever the direction and ties by UUID ascending; `due` and
`priority` are item facets and are unset on a section, exactly as on a board's
section cards. The sorter is the S6 `TomPropertySorter`, not a second one.

**A category list is validated where every write passes**
(`webworkApplyDomCommand`): `setCategories` and `createSection` refuse an entry
whose name breaks D2 §3.2 (`webworkValidateCategoryEntry`), on the worker's
replica at the script's call and again on the owner.

**A failed run leaves the document as it found it, `dirty` included.**
`WebworkDocument.runGroupAsync` counts the writes its own context made; when
the rollback finds that every write the document saw while the group was open
was the group's, it restores `dirty` and `unsavedSectionIds`, so a failed or
cancelled run on a clean document is clean again and serializes byte-identically.
When something else wrote meanwhile the flag stays as the rollback set it.

**`WebworkScriptContext`** is D32 §4.2's `ScriptContext`: the run's DOM, the
invoking section, the sheet a sheet-scoped run is bound to (`currentSheet`),
the arguments, the profile and the resolved permissions. The worker builds it
per run; the interpreter binds `document`, `dom`, `section`, `currentSheet` and
`args` to it.

## The D35 agent tool registry

`lib/src/agents/` holds the D35 §3 surface: the error set, the argument schema,
a tool, the **closed registry of ten** (four read, six write), and the context a
call runs against. It is here and not in `tom_webwork_ai` because none of it is
a network surface — it is logic over D2 and D32 (D35 §1.3, seam S26).

Three properties carry the design.

**One registry, several presentations.** A presentation renders the registry; it
never extends it (§7.1). Two exist: the script-facing bridge corpus
`tom_webwork_scripts` registers under `agentsApi`, and the agent-facing one §7
describes. Both call the same `AgentTool<WebworkAgentToolContext>` objects with the same
`WebworkAgentToolContext` shape, which is what makes "not two definitions"
structural. The registry is **closed by type**: `AgentToolRegistry<WebworkAgentToolContext>` has
no public constructor, so the only values are `webworkAgentTools` and the
subsets `where` filters out of it, and a presentation cannot be handed a tool
the closed set does not hold.

**The recursion guard is derived, not listed.** §2 forbids a script from
reaching the execution half of the surface, because a script that could call
`webwork_run_script` would make the agent → script → agent call graph unbounded.
That is expressed once, as `needsExecution` on a tool, and consumed once,
as `webworkScriptAgentTools` — the registry filtered by it. An eleventh tool
that runs a program is excluded from scripts by the declaration §5 already
requires it to carry, and seam **D35-2** fails the build if a presentation
reaches for the unfiltered set instead. Authoring stays offered: creating a
`script` section is not running one, which is §3.4's whole point.

**A tool is not a second write path.** Every write goes through the DOM (seam
S8). In a worker isolate that is not a preference — the model there is a
replica, and a write that bypassed the sink would change it and never reach the
document the user is editing. The raw document is held privately and surfaces
only as the two *read* walks the read tools reuse rather than reimplement: the
D2 §5 index and the D2 §6 table of contents (seams S9, S10). The index is
rebuilt per query, because a call may follow a write the same run made and an
index built once would answer about the document as it was when the run started.

**Every tool reads and writes through the D35 §4 scope-bound proxy**
(`WebworkScopedDom`, seam S31), and `WebworkAgentDocument.dom` is typed as it,
so an ordinary handle cannot be passed by mistake. A password section is
structurally absent from it — not enumerated, not addressable (answered exactly
as an unknown id), never found, not counted, not in the table of contents — and
a parent's child slot holding one is `isOpaque`: it keeps its index, because
child-slot operations are index-based, and carries nothing else. The proxy asks
the one S9 predicate and holds no type test of its own. Its writes go through
`WebworkScopedDomSink`, which refuses a command naming an absent section as an
unknown id and one whose effect reaches an absent section — deleting, moving or
unlinking a subtree that holds one — as a `WebworkDomVisibilityException`, which
a tool reports as `E_SUBTREE_NOT_FULLY_VISIBLE` and which never says why. The
user's own handle (`WebworkDom`) is untouched.

**Every call carries a D35 §5.1 invocation record** (`AgentInvocation`),
which the context takes as a required argument and reads its two grants from —
the D31 §2.1 `scope` and `allowScriptExecution` — so neither can be set any
other way. The record is immutable, and its `origin` is a closed enum whose one
value is `local-agent`. The scope is a `AgentScope {allowedIds?,
allowedTypes, allowWrite}`, immutable, with `password` inexpressible in it;
unless the minting action passes one, it is `agentTools.defaultScope`'s write
and type grants with any id (`webworkDefaultScopeOf`).

**One guard, five gates, one order** (D31 §2.2). `agentGuard(scope, target,
write:)` answers the gate that refuses a target, or null: **1** structural
password exclusion — asked of the proxy's own predicate, before any grant, so a
password section is refused under every scope, one naming its id included; **2**
the write gate; **3** the type gate; **4** the id gate; otherwise allow. Every
target every tool names passes it through `WebworkAgentToolContext.admit`, reads
and writes alike, and whether a target is written is the tool's `isWrite`
declaration, carried with the call — so a write is no longer refused as
read-only before anyone has asked whether its target is a password section. A
section being created is a target too (gate 4 admits it through its parent); a
move guards the section and both child lists. Gate 1 answers `E_NOT_FOUND`
exactly as an unknown id does, gate 2 `E_READ_ONLY`, gates 3 and 4
`E_OUT_OF_SCOPE` with a message naming the gate and never the type. The reads
that enumerate — `webwork_find_sections`, `webwork_get_toc` — leave out what
the guard refuses (`shows`). A script run reaches the whole proxy, so
`webwork_run_script` and a create with `run: true` are admitted only under a
scope that covers every type and any id, refused at gate 3 or 4 otherwise,
before consent is asked. The audit entry's `gate` names the refusing gate (1–4)
beside the reason (`password-excluded`, `read-only`, `type-out-of-scope`,
`id-out-of-scope`).

**Each write call is one D2 group** (D35 §3.1 step 4): `WebworkAgentDocument.runCallGroup`
wraps the call's writes, so a call is one Undo outside a run and one step of
the run's group inside one, and a call whose step fails rolls back what it had
written. `E_TRANSACTION_FAILED` names that step — one past the mutations the
call applied, on the handle's meter — in the message and as `step`. A document
over a replica (`replica: true`, a script's agents corpus in the worker) opens
no group: its writes are forwarded as they are made, and the run's group on
the owner is what rolls them back. `AgentInvocation.mint` cannot grant script execution;
`withScriptExecution` grants it only when handed the §5.4 residual-risk
statement verbatim, as proof it was shown. That statement is written once, as
`webworkAgentResidualRiskStatement`, and the framing audit fails if it is
softened or removed. The invocation also carries the §10 run budgets, which
come from the `agentTools` settings group (`WebworkAgentToolSettings`). That
group refuses a fragment claiming `allowScriptExecution`, because consent is
never a setting. Nor is it anything else that arrives:
`test/woneqr58_consent_test.dart` (§6.7) feeds the record every settings layer
carrying the flag at any depth (each refuses it), every accepted settings value
(each mints without it), credentials as the §5.4 proof (refused), and every
remote origin spelling (refused), and checks that neither factory takes a
credential, an origin or the flag; the D35-5.2 seam holds the call sites. The group also carries the agent surface's master switch,
`agentTools.enabled` (default on), and its default scope,
`agentTools.defaultScope` (`WebworkAgentDefaultScope`: `allowWrite`, and
`allowedTypes` — null for every type, otherwise a list of format types in the
format's order, `password` refused by the decoder).
`webworkAiSwitchFor(agentTools: …)` conjoins the switch to the D13 §4.2 AND
(`WebworkAiSwitch.offByAgentTools`). `WebworkHostedAgentToolContext` is the
context over a real `WebworkScriptHost`: its `webwork_run_script` runs the
section under `ScriptProfile.agent` with those budgets, so exceeding either
rolls the run back. A failed run is `E_SCRIPT_FAILED` naming its 1-based step —
one past the mutations it applied — in the message and as `step` on the
refusal. `webwork_create_script_section` with `run: true` runs the create and
the run as one D2 group: one undo entry, or nothing left if the run fails.

**Every call is recorded in the D35 §6 audit trail** (`AgentAuditLog`, which
every context requires). The entry is D31 §4's shape (`AgentAuditEntry`), and
it is made inside `AgentTool<WebworkAgentToolContext>.call` around validation, the gates and the
body. The body is private to the tool, so no presentation can run a tool
without recording it. `AgentToolRegistry<WebworkAgentToolContext>.invoke` records a call naming a
tool that does not exist as well. The entry's `entry` field is stamped by the
presentation (`agentAuditEntering`): a native call records `agent`, and
`AgentInProcessMcpServer` stamps `mcp` on its own calls whatever context the
binding was built with.

Writes are seen where every DOM write happens, `webworkApplyDomCommand`, through
an observer the recording installs as a zone value for the length of its call.
So each D2 operation is one entry. An agent's script run is framed as the run,
its mutations and a terminal entry, and a run that rolled back keeps its entries
as `rolled-back`. A denial records the true reason — `password-excluded` behind
an `E_NOT_FOUND` — through an audit-only field of the exception that the
caller's refusal never renders. An entry holds operations, ids, digests and
sizes, and has no field that could hold content.

`AgentFileAuditLog` persists the trail on the device: one file per batch
under the UTC day it was written, never rewritten, with whole days deleted
after `agentTools.auditRetentionDays` (default 90).

**The agent-facing presentations (D35 §7)** are generated from the same
registry, so no presentation holds a tool list of its own:

- `AgentToolBinding` is the per-request `{invocation, registry}` a
  tool-capable provider receives on `LlmRequest.toolBinding`. It renders
  native declarations (`{name, description, input_schema}`) and dispatches the
  model's calls back through `AgentToolRegistry<WebworkAgentToolContext>.invoke`. A refusal is
  answered to the model rather than thrown, each call is a numbered step, and a
  call after a failed one is refused rather than performed.
- `AgentInProcessMcpServer` is the MCP presentation. It is a JSON-RPC handler
  called directly (`initialize`, `ping`, `tools/list`, `tools/call`) and binds
  nothing.
- `AgentRun.execute` is the §7.4 multi-call run, a proposal under
  `AgentPreviewThenApply` (below). The model runs inside one D2 group per
  offered document (`runAtomically`), so a failed call or an unreachable model
  rolls everything back and names the 1-based step. A successful run is
  previewed in place while the groups are open, and keeping it leaves one undo
  entry per document written; the audit is staged and committed once the run's
  fate is known.
- `AgentRun.dryRun` performs planned steps on clones. A run's preview
  carries the same dry run of its own calls (`AgentRunOutcome.dryRun`),
  replayed from clones taken before the first call, with every id the run
  minted followed to the id its replay minted — so the preview can say which
  calls the guard would refuse, and which depended on a script step a dry run
  does not perform.

**Preview-then-apply is one mechanism** (D13 §7, seam S16).
`AgentPreviewThenApply.run` takes a proposal through propose → refuse →
confirm → apply inside a `AgentAtomicScope` — one D2 group per document it may
write (`webworkAtomicOver`, or the agent context's `runAtomically`). A proposal
that writes while it is made (an agent run) writes into those groups; one that
is text until accepted (a §5 completion) writes in `apply`, inside the same
groups. Rejecting, a refusal and any failure are the groups' newest-first
rollback with nothing recorded; acceptance is one undo entry per document. The
outcome (`AgentProposalOutcome`: accepted, rejected or failed, with the
proposal, the refusal or the error) is returned, never thrown. The shell's §5
actions and `AgentRun` both go through it; neither keeps a second one.

A document whose effective AI state is off (D13 §4 rule 2) is decided by the
context's `withholding` resolver — the same `WebworkWithholdingResolver` the
shell assembles prompts through, asked per call by locator. Such a document is
not listed by `webwork_list_documents` and not searched by
`webwork_find_sections` without a `scope`; a call that names it, a `scope`
included, is `E_AI_DISABLED`. A script run's result is bounded to the
provider's budget (`webworkBoundScriptResult`). The context leaves `resolve`
overridable, because the D31 §2 scope gates are per-document verdicts and that
is the one place a document is named.

## Entry points

Four libraries, split by what they force a consumer to link. The storage port,
media, cache and offline journal they build on are `tom_core_storage`'s
(`../../tom_ai/core/tom_core_storage`), whose default entry point the default
library may reach and whose `io.dart`, `web.dart` and `cipher.dart` it may not:

| Library | Pulls in | For |
| --- | --- | --- |
| `package:tom_webwork_core/tom_webwork_core.dart` | nothing beyond `yaml` / `archive` / `crypto` (pure Dart: the one SHA-256) | the model, the bundle store, search/TOC/merge — the plaintext path, **KDBX-free, network-free and `dart:io`-free** |
| `package:tom_webwork_core/tom_webwork_kdbx.dart` | `tom_kdbx_store` (its own KDBX types over `tom_kpasslib`) | the KDBX container: `WebworkKdbxStore`, `TomKdbxKeyProvider` (the KDBX binding of the key port), the settings store |
| `package:tom_webwork_core/tom_webwork_github.dart` | `tom_github_api` + an HTTP stack | issue-thread annotations (D11 §6); GitHub-backed storage is `tom_core_storage`'s `github.dart` |
| `package:tom_webwork_core/tom_webwork_io.dart` | `dart:io` | the local filesystem over `tom_core_storage`'s `io.dart`: the directory save/load pair, the directory ↔ ZIP repackaging pair (`webworkZipFromDirectory`, `webworkDirectoryFromZip`) |

**Sharing a test helper between packages.** A package's `test/` directory
cannot be imported from another package, so a helper two packages' suites need
lives in a library of its own, named as a dev dependency. Support any Tom
package's suite can use is in `tom_ai/basics/tom_test_support`: the roots found
by landmark, the Dart CLI resolver, the network wait and the live-GitHub
contract. A test double lives beside the port it stands in for, in that
package's `testing.dart`: the in-memory remote in
`package:tom_core_storage/testing.dart`, a fake provider run in
`package:tom_llm/testing.dart`, the in-memory GitHub in
`package:tom_github_api/testing.dart`, and the golden harness and the
`WidgetTester` wait in `package:tom_ui_testing/tom_ui_testing.dart`. Only a fixture
that is Webwork's is in `tom_webwork_testkit`. A helper one package uses stays
in that package's `test/support/`. The seam audit fails a test that reaches
into another package's test tree, a shipped dependency on `tom_test_support`
or the testkit, and a `lib/` importing either or any `testing.dart`
(TEST-SHARE).

The split is load-bearing, not cosmetic. Importing the first alone is what
keeps a plaintext-only build free of the KDBX layer and of any
network code — and, in the `dart:io` case, what keeps the **web platform**: a
library that imports `dart:io` does not link under dart2js at all, so a single
import in the wrong file would take web away from every consumer, not just the
one that wanted a file.

D3 §5 is why the io half is *absent* on web rather than present-and-throwing.
The platform matrix gives web **the remote tiers only** — GitHub and git on
a server, no local-FS backend — so a stub would convert a link-time guarantee into a runtime surprise
and would be the per-platform behaviour fork the same section forbids. Which
backends a build gets is a **composition-root** decision: the desktop app
imports this library and registers the local filesystem; a web root registers
GitHub and git on a server and never imports it.

`test/wonecodeprpb3_web_safe_core_test.dart` executes the guarantee rather than
asserting it, with two guards that catch disjoint failures: a real dart2js
compile of the default entry point (the only thing that catches 64-bit integer
literals, which are a hard error there and a silent success on the VM), and a
static walk of the in-package import closure (needed because `dart compile js`
from the plain Dart SDK *accepts* `dart:io` — the SDK ships a throwing stub,
and Flutter's web SDK does not).

## Example

```dart
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

const idRoot = '00000000-0000-4000-8000-000000000001';

Future<void> main() async {
  final doc = WebworkDocument(rootId: idRoot)
    ..createSection(
      id: idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
      categories: const ['project-alpha'],
    );

  const store = WebworkBundleStore();
  final medium = TomMemoryBundleMedium();
  await store.save(doc, medium);

  // One file per section, plus the root manifest. The filename carries the
  // headline so a human can find it; the reference key stays the UUID.
  print(await medium.listFiles()); // [handbook--00000000.webwork.yaml, webwork.yaml]
  print((await store.load(medium)).sections[idRoot]!.headline); // Handbook
}
```

The compiled form of this section is
[`example/readme_example.dart`](example/readme_example.dart): every fence above
appears there verbatim, so a snippet that drifts from the API fails a test
rather than a reader.

License: BSD-3-Clause (see `LICENSE`).

Quest context: `_ai/quests/webwork/` (D1, D2, D3, D28; strategy §2.1, §5.1).

Status: 0.1.0 — green under `dart test`. The live GitHub suites run when
`GITHUB_TEST_TOKEN` **and** `TOM_LIVE` are set and skip cleanly, naming
both, when either is not; see `testaccounts.webwork.md`.

**Run the live suites through `dart run tool/run_live_tests.dart`.** They all
target one repository, one hourly REST budget, one 30/minute search budget and
one uplink, so they may not run together — and the runner is what keeps them
apart, by passing `--concurrency=1`. It is also what retains each run's full
output and re-prints the failing assertion last, so a failure that will not
reproduce is still readable afterwards.

It is also what **switches them on**. Every live suite gates on `TOM_LIVE`
beside the credential, and the runner sets it for its child; a token alone is
the normal state of a developer machine and of `testkit :test`, and until that
gate existed it started every live suite at once — `LiveGitHubLock` kept two
of them off one repository, but the suites together total about fifteen
minutes, so the last to acquire outlived a `setUpAll` and was killed, twelve
minutes in, with failures that were about scheduling and nothing else. Now a
credentialed `dart test` over the package takes 17 s and reports each live
suite as a skip naming both variables (woneprpd97; C80-04 and C80-05 hold the
runner to setting it and the suites to gating on it). To run one suite
directly, set it by hand: `TOM_LIVE=1 dart test test/<suite>.dart`.

A plain `dart test` with `TOM_LIVE` set by hand does not serialise them.
It starts them together, and what stands between two suites and one
repository is then `LiveGitHubLock`, which every live suite takes. The
lock is a ref in the scratch repository (`refs/webwork-live/lock`), taken with a
create and heartbeated and broken by fast-forward pushes, so it also serialises
suites on **different machines** sharing the token — which the runner's
`--concurrency=1` cannot, since it orders suites on one machine only.
Queueing on it is correct but slow, and it can outlast a `setUpAll` — a timeout
on that path is the intended loud failure, not a defect to tune away. The
serialisation cannot be moved into the suites themselves: **`setUpAll` is
bounded by twelve minutes, fixed.** `package:test_api`'s `Declarer` builds the
`(setUpAll)` synthetic test with `_metadata.change(timeout: const
Timeout(Duration(minutes: 12)))` — a replacement, not a default — so the
library `@Timeout`, a `Timeout.factor`, the `--timeout` flag and a per-test
`timeout:` are all overridden for it rather than ignored; only
`--ignore-timeouts` lifts it, and that lifts every timeout in the run. That is
the whole of what killed two suites at exactly 12:00 under a full `dart test`
(woneprpd98; C80-06 pins the constant to the resolved `test_api` source, so a
release that changes it fails here rather than in a suite header). A suite
therefore cannot buy itself room to wait in, and ordering the queue would not
help either, since the suites together total about fifteen minutes.

**The standing live-verification bar is spaced, not consecutive**
(woneprpd100): **ten green full runs, each at least twenty hours after the last
one counted, with no red run in between.** "Ten consecutive full runs" was the
bar before and it cannot be met: the runs trip GitHub's secondary rate limit
on their own. Measured 2026-09-22 — one full run creates about 40 MiB of
content (`B15L-1`'s ceiling upload) plus the D11 suites' issue churn; twelve
runs back to back, about 480 MiB in four hours, and the thirteenth was refused
on its first run with a secondary-limit 401 while the primary quota read
5000/5000 and `GET /user` answered 200. One run a day is about 40 MiB, an order
of magnitude under that. The bar is read off a ledger:
`dart run tool/run_live_tests.dart --ledger` runs the full set once, appends a
row to the machine-local `testlog/live/ledger.tsv`, and prints where the bar
stands. It refuses `--scale`, `--name`, `--file` and `--repeat`, since a subset
or a burst standing in for the whole is exactly what the spacing rules out. A
run closer than twenty hours to the last counted one neither counts nor resets
— unless it is red, which always resets — and a run in which everything
skipped measured nothing and is passed over. The run is started by hand, from
this package, on the host holding the credential — at most once a day is what
counts toward the bar, and nothing schedules it (`liveBarStatus` and
D100-01..06 pin the rules).

`dart run tool/run_live_tests.dart --history` reads those logs back and runs
nothing: per invocation, the tests that failed in each run and every
`live settle:` line; across all of them, each test that has failed and in how
many of the runs it ran in, marked INTERMITTENT when that is some and EVERY RUN
when it is all. `--since YYYY-MM-DD` narrows it (D162-1..5 pin the reading).

One caveat applies to the live GitHub suites when they *are* credentialed.
GitHub serves ref reads from replicas and gives no read-after-write guarantee,
so a poll issued moments after a push can still be answered with the pre-push
sha. The backend handles this: an accepted ref write is compare-and-swapped
against the primary, so `TomGitHubStorage` records what that write
established and, for a bounded `refReplicaWindow` after its last write,
declines every answer it knows is behind — any commit it moved the branch past
(the whole chain, so two quick writes do not leave the commit two behind
trusted), a 404 after its own create, and a cached snapshot a `304` would serve
once it has written past it. After the window a replica still lagging is
believed, which is what lets a genuine force-push rewind be honoured. What it
cannot compensate for is *another device's* write, which is simply not readable
yet; the poll loop converges on a later tick, which is D28 §4's invariant that
push only shortens latency.
