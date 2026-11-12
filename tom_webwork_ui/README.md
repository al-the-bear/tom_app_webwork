# tom_webwork_ui

Webwork's **application shell** (D4) — the VS Code / Tom Forge-like
desktop/tablet and phone layouts over the `tom_webwork_core` model, hosting
more than one document at once:

- **`WebworkShell` / `WebworkAppState` / `WebworkAppScope`** — the shell picks
  its layout by the window's **shortest side** against the 600-lp breakpoint
  (§1.1), so a rotated tablet stays on the desktop shell but a phone gets the
  phone shell in either orientation. `WebworkAppState` is the composition root
  the widgets read, and it is the **session**: every open document, and what
  spans them — workspace, lifecycle, keys, registry, search, tree, categories,
  sync, annotations, settings, AI. What belongs to one open document is one
  `WebworkDocumentState`: its D2 §7 history, its
  search subscription, its todo and event indexes and the shell's reactions to
  its change stream, bound when its model is bound and released together when
  it closes. A host has one session state; the Forge adapter too, with one
  Forge editor per document over it.
- **`WebworkWorkspaceController`** — panes and tabs. Up to **four** side-by-side
  panes (a fifth split is refused, §2.2), each with its own tabs and its own
  share of the width (`WebworkPane.weight`), tabs draggable between panes and
  onto a pane's edge to split it. Its `layout` is the `WebworkWorkspaceLayout`
  written to device settings and restored on start. Documents are held as **`WebworkOpenDocument` handles**, not
  bare models, because the handle carries the container revision the next save
  compares against.
- **`WebworkWorkspaceController.resolver`** — the open documents as a
  `WebworkDocumentResolver`, which is what every surface that follows a
  cross-document `$ref` is given: the Explorer tree, the breadcrumb, the §6 TOC
  panel, the D13 context assembler and both §8 export flows — all of which render through the one §7 walk. It is live rather
  than a snapshot, because `documents` builds a fresh map on every read — fine
  for a one-off, wrong in a render path called per frame and wrong again for a
  resolver held across an `await` while another document opens.

  The three navigation surfaces passed **nothing** until `woneprpc23`, so a
  child living in another *open* document rendered as `unresolved` in the
  Explorer while sitting in a tab two panes over. Worth knowing as a shape: a
  resolver parameter that defaults to "see nothing" is one a caller can forget
  silently, and the three that forgot it were the most visible surfaces in the
  shell.

  Those surfaces now read **`WebworkAppState.resolver`**, which layers the
  open set over **`WebworkReferencedDocuments`** — the documents loaded only
  because a reference reached for them (D3 §2.4). They are held **hidden**: they
  resolve, and they add no tab, tree, sync unit, search entry or undo history.
  The section frame (`WebworkEmbedView`, and a sheet's section cell through it)
  loads an unloaded document when it draws the reference — "Loading …", then the
  section — through the lifecycle's open path and the P8 key flow; a declined
  key or an unreachable backend is a marker naming the reason, which a tap
  retries. The Explorer offers such a reference as an expandable node and loads
  it when expanded; drawing the tree loads nothing. After a document opens, the
  shell **prefetches** the documents it refers to directly, in the background,
  without a key prompt and without reporting a failure (`prefetchReferences`
  turns it off). A print loads into the same set. Opening a hidden document
  explicitly reads it afresh and drops the hidden copy.

  A reference into **another storage backend** (D3 §2.2 — a locator's backend
  is its scheme) never resolves and never loads: the frame and the Explorer
  draw it as "reference to another storage backend", and the section picker
  lists such a document with every section disabled and the backend named.
  `webworkInsertReference` is given the holder's locator, so the refusal is
  typed (`WebworkReferenceRefusal.crossBackend`) whichever path asked.
- **`TomEditingSurface`** — a content body marks the subtree the keyboard
  edits in, naming its kind (rich text, a cell editor, a password field) and a
  `perform` over the closed `TomEditingCommand` set. A host reads the real
  focus through `tomFocusedEditingSurface` rather than asking the body;
  `tomPerformFocusedTextCommand` is the performer for a surface built on a
  Flutter text field. The Forge adapter's action set rests on it (D12 §3.1).
- **`WebworkContentViewRegistry`** — the seam that keeps this package on
  `tom_webwork_core` alone. A content package registers a body builder per
  `WebworkSectionType`; the shell owns the section frame (headline, breadcrumb,
  view-mode toggle, category chips, annotation counts) and the §1.3 source view,
  and never hard-depends on `appflowy_editor`, `pluto_grid`
  or `table_calendar`. Unregistered types get a read-only fallback
  (`WebworkFallbackSectionBody`), so the shell is functional before anything is
  wired in: it names the type and shows the section's YAML fragment, the same
  text as the per-tab Source view, monospaced. In wave 1 it draws `dataset`.
- **`WebworkSectionView` / `WebworkHeadline` / `WebworkRenderScope`** — the §3.7
  scope-aware **frame**, beside the registry above for the same reason: it draws
  *any* type, so it belongs to no single content-type package. It rebases
  headline levels and indentation to the host context — a heading deeper than
  level 6 is drawn as a **bold paragraph** and not as a level-6 heading, which
  is the one signal that the hierarchy went deeper than it could be shown
  (`WebworkHeadline` is handed core's `WebworkRebasedHeading`, the level and
  whether it was clamped) — leaves the stored section
  unchanged, stops at D5 §6's two refusals (a **collapsed embed** past depth 8
  opens its section as a tab through `WebworkRenderScope.onOpenSection`, which
  the shell supplies and a standalone rendering leaves unset; a **cycle**
  offers nothing), carries one control that opens the embedded section in a
  tab through the same callback (D6 §3.3: an embed is a view, and the section
  is edited in its own tab), and takes the **body** from the registry — since woneprpc55 there is
  one type-dispatch table in the shell, not two. The registry's `readOnly` flag
  already argued the general case; `WebworkContentViewContext.depth` is the same
  position about scope, with **depth 0 meaning "as itself"** (a tab, a merge
  pane: no rebasing, no indent, no headline in the body, because the shell owns
  that chrome).

  **Indents compose (D5 §6).** A frame is drawn inside its host's frame, so it
  adds **one** step to where its host stands (`WebworkSectionView.indentFor`)
  and never `depth - 1` steps, which counted every level above it a second
  time. An embed under a list item stands at that item's depth — the text body
  indents the embed block by the list depth core's projection records — and the
  embedded section's own lists are indented from there.

  **`WebworkSectionBody`** is what both the frame and a tab put in that body
  slot: the registered body, followed by every `embedded: true` child slot the
  body does not place itself (core's `webworkUnplacedEmbeds`, the D5 §7
  visitor's rule). A text body places an embed at its `webwork-embed` block, a
  sheet in its section cell and a script at its D33 §6.3 `//` marker; a
  checklist, calendar or board has no place for one, so its embedded sections
  (a promoted todo item, an extracted range) are drawn below it — D5 §1.1's
  "the host is visually unchanged". A body registered with `placesEmbeds:
  true` draws them itself and gets no slot list: that is
  **`WebworkContainerBody`**, whose children are its content — each through the
  §3.7 frame one level deeper, embedded children first and then sub-sections
  (the D5 §7 walk order print uses), each collapsible to its headline, and an
  empty container saying so. Each is a
  `WebworkEmbedView` one level deeper, so the frame's rebasing, depth-8 and
  cycle guards and "open in a tab" control apply. A `source` view draws only the
  stored content. The script body itself replaces each marker line with the
  section it names when it is drawn inside a host; its own editor keeps the
  marker as an editable line and draws the sections beneath the editor, each
  labelled with its marker's line. A marker that no child slot carries, and an
  embedded slot that no marker places, are each drawn by the script body as a
  placeholder naming the reference (D33 §6.3) — at the marker's line, and the
  slot after the source — in both views; neither is removed, and the frame
  does not add the slot again.

  **A password section in a frame is its projection** (D10 §1, §3.4): the
  headline, and a line saying its fields are shown in its own tab. No field is
  read, whichever registered body the type has and whether the host is a KDBX
  document or a plaintext one referencing it. In its own tab the registered
  body draws it — `tom_webwork_passwords`' read-only D10 body in both roots —
  and the shell's fallback, reached only in a build with no such body, says
  that the build cannot open encrypted documents rather than that an editor is
  missing (WONEQRC3-C3). The merge view's password table compares the two
  sides' secrets by digest (`WebworkPasswordFields`), never by text (W12-59).

  **A reference that does not resolve is a placeholder, never a gap or a
  crash** (D5 §3.3, D6 §3.1). The marker carries the raw reference and a
  retry (`webwork-embed-retry`), and says which of two things it is: **not
  loaded** — the document it names is not open — or **not there** — the
  document holds no such section. A tap re-resolves; with the shell's
  referenced set the "not loaded" case loads the document instead, as above.
  A `ref` that is missing or not a reference at all is a marker naming what
  was stored (`webwork-embed-invalid`), drawn rather than thrown during build.

  **An embed renders under the host path's categories** (D6 §5).
  `WebworkContentViewContext.categories` is the section's effective set along
  the path it is drawn on: a tab resolves it down the slot path it was reached
  by, the frame applies an embedded section's own list on top of its host's
  (`webworkEffectiveCategories`) and shows the result as a line of chips, and
  hands it on, so nested embeds compose. A section's own document path does not
  enter into it — the same section embedded in two hosts can carry two sets.

  **A host can open a section on one block.**
  `WebworkContentViewContext.focusBlockId` (set through
  `WebworkSectionView.focusBlockId`) names the block — opaque to the shell,
  like a reported selection — that the body should show and mark. The D8 §7.2
  board overlay uses it to open an item card's todo section on that item. It is
  not carried into embeds: it answers one gesture, not every section drawn
  inside the one it was meant for.

  **An opaque section** — a type this build does not know (D6 §1) — is drawn by
  the registry as `WebworkUnsupportedTypeBody`, the "unsupported type"
  placeholder, wherever it is drawn and whatever a composition root
  registered; its source view shows the stored fragment read-only, and a
  source edit is refused.

  `WebworkRenderScope` carries the rooting document, the registry and the `$ref`
  resolver as one value, because §3.7 rendering recurses and every level needs
  all three again. `WebworkAppState.renderScopeFor` builds it
  (`WebworkRenderScope.over`) over the workspace resolver, which resolves a
  reference **relative to the document that holds it**; the frame re-roots the
  scope in a referenced section's own document (`rootedIn`) before drawing it,
  so that section's references resolve from where they were written. Every content package that draws an embedded or referenced section —
  documents, spreadsheets, calendars, todos — reaches the frame here, which is
  what lets three of them do so without linking `appflowy_editor`. The recursion
  is bounded by D5 §6's cycle guard and depth-8 nesting limit.
- **Derived views, not maintained sets** — three things the shell used to keep
  and now reads. `isDirty` is a projection of the open documents' own flags, so
  a writer with no widget behind it (a script run, a merge, an agent tool)
  dirties a document without anyone calling a method; `documentSaved` is the
  one notification left, because a store clears `WebworkDocument.dirty` inside
  a save and "was persisted" is not a §8.2 change to the document. The **D2 §5
  search index** is followed (`WebworkSearch.follow`) rather than rebuilt on
  open, so an edit is findable with no close and reopen. And a converged
  **`WebworkTodoIndex`** is held per open document (`todoIndexFor`) and handed
  to `WebworkBoardsOverview`, which would otherwise re-parse every C3 body of
  every open document on a panel that rebuilds per keystroke. All three ride
  the **one** per-model subscription that also relays §8.4 conflicts and drives
  the repaint — D2 §8.2 says there is no other change-propagation channel, and
  a second one is maintained by convention and fails silently when a surface
  forgets it.

- **Sync status surface (D28 §8)** — `WebworkSyncController` →
  `WebworkSyncIndicator` / `WebworkSyncNowButton`, per-document,
  per-storage-location and workspace-aggregate, including the "Offline — N
  pending changes" state. A storage location (D3 §4, `webworkSyncLocationOf`)
  is a GitHub repository or, for any other locator, the folder holding the
  document; `WebworkSyncController.locations` rolls each one up the way the
  workspace is rolled up, `WebworkSyncIndicator(location: …)` shows it, and
  the workspace tooltip names every offline location with its own count
  (`WebworkAggregateSyncStatus.offlineLocations`). The status line adds the
  active document's location when it holds more than one document and the
  workspace spans another. With unsynced work a document says "Unsynced
  changes" or "N pending changes", and a rollup — workspace or location —
  counts documents instead, "N documents unsynced", so the line never shows
  the document's words twice. The controller is always present and simply
  empty for a local-only workspace, so no call site null-checks it. The line
  and the widget are `tom_reusable_ui`'s (`TomSyncPresentation`,
  `TomSyncIndicator`); `WebworkSyncIndicator` binds them to the controller —
  which statuses are summarised (`webworkSyncPresentationForDocument`,
  `…ForLocation`, `…ForWorkspace`) and where a click goes.
- **A conflict with nothing to compare (D5 §5, D1 §9.6)** — a §8.4 record
  read back without its superseded state is listed after the conflicts that
  can be compared, and its row says "nothing to compare". The side that
  cannot be shown has no take-button, since its absence is not a deletion,
  and the confirming button reads "Keep this version". The status line counts
  it as any other conflict.
- **Three-way merge view (D5 §5)** — `showWebworkMergeView` renders base / ours
  / theirs through this same content-view registry with `readOnly: true`, and
  degrades to two panes when the base is missing. The view is
  `tom_reusable_ui`'s `TomMergeView`; Webwork supplies its three row kinds
  (a merge conflict, a §8.4 record, an annotation conflict), registers its two
  renderers (`webworkMergeRenderers`: a section through the content-view
  registry, a password or annotation item as a `TomMergeFieldTable`) and
  writes what is confirmed. It is joined to sync by
  design: `recordConflicts` is the **one** entry for a conflict and
  `showWebworkMergeView` the one exit, so save-time and sync-cycle conflicts
  share a single queue — which is what makes "D28 adds no new conflict UI"
  structural rather than a convention. A caller with conflicts of its own
  hands them over directly (seam S13): `showWebworkMergeView(conflicts:)` /
  `WebworkMergeView(conflicts:)` takes a `WebworkDocumentConflicts` of any
  `(base, ours, theirs)` triples (`webworkSectionConflict`), shows those
  and nothing else, and resolves them as it resolves the queue's. **Confirming
  a resolution is one undo entry**: core's `webworkResolveSectionConflict`
  writes the chosen version through the D2 field updates (D5 §9) — the section
  keeps its identity — and retires the §8.4 record in the same group, so undo
  brings back the previous version *and* the record, and redo retires both
  again (D2 §7). That is also the one case where a record leaves the queue
  without the view — `WebworkAppState`'s relay retires a record the document
  itself no longer holds, by identity, so the queue never lists a conflict the
  document has settled.
- **Collaboration stores (D11)** — `WebworkAnnotationController` holds one
  `WebworkAnnotationStore` per **folder**, refcounted by the documents that need
  it, because §1.1 scopes a collaboration file to a folder while the shell opens
  *documents*. Two documents in one repository therefore share one store, one
  issue cache and one merge state; the last close in a folder disposes exactly
  one store, which matters because this is the only object in the shell that
  genuinely needs disposing (a broadcast controller, and an HTTP client on the
  GitHub backend). The store feeds `WebworkTodoIndex` and `WebworkEventIndex`,
  so §6.1 sidecar appointments and anchored todos reach the calendar and the
  board; `offlineFailures` reaches the status line, because §7.3 deliberately
  lets `flush()` succeed once a write is journalled — and the indicator is
  **selectable**, calling `retryUndelivered` across every folder holding a
  queue, since `flush()` returns early when nothing is dirty and a user with
  undelivered writes and no further edits had no way to send them. The
  controller also puts the folder's collaboration container on the **D28 §9
  loop** (`sync` + a root-supplied unit factory, because the encrypted codec
  sits behind an entry point the shell may not name): membership follows the
  store exactly — an open joins, the last close leaves, and a §5 migration or
  §4.2 conversion re-tracks under the new locator. An issue-backed folder has
  no container and joins as a **retry member** (`TomSyncRetry`): its D11
  §7.3 queue is tried on every tick that finds something waiting, and the
  indicator is redrawn when it empties. A rate limit on that backend is a
  **wait**, not an undelivered write: the store pauses, the retry member
  reports the instant as `notBefore`, the timer wakes for it, and the
  indicator says the wait by kind ("waiting until ~14:05" for a block) and is
  selectable only through a throttle, the line "Sync now" draws. While a unit is alive the store writes **nothing** and clears
  nothing, which is D11 §9 criterion 17's one-writer rule enforced by the
  unit's existence rather than by a branch a root has to remember. A backend that cannot be
  opened is **reported** (`WebworkShell` raises the dialog) and never swapped
  for the other one — §5 admits no fallback. Which backends exist is a
  composition-root decision: the controller takes a store **factory**
  (`(scope, backend, form)` — the controller is the one reader of the D3 §1.2
  `collaboration` group and hands the factory the §4.2 form beside the §5
  backend, so a root cannot bind one half of the group and not the other), and the
  factory hands back a `WebworkAnnotationStoreResult` rather than a bare store,
  because deciding a folder's §4.2 container form means *looking at the folder*
  and looking can find something worth saying. The §4.1 both-present case is
  that something: a folder holding an encrypted and a plaintext collaboration
  file is served by the encrypted one while the plaintext one is silently
  ignored, so annotations somebody wrote are not shown and new ones will not
  join them. It surfaces as a `WebworkAnnotationNotice` — a snack bar, not the
  dialog an error gets, because the store *opened* — and is consumed on display
  for the reason the D13 §8 notice is. `WebworkAppState` carries a fourth
  notice queue beside those three, and the difference is who fills it: the
  other three belong to controllers the shell owns, while this one is for a
  finding a **composition root** made about a subsystem the shell may not name
  (S26) — the D3 §1.4 settings container that would not open is the first. It
  carries a `TomDiagnosticNotice`, so the root logs and the shell shows the
  same object and the two cannot drift. Notices pending before the shell mounts
  are drained when it attaches; errors are not, because raising a modal out of
  `didChangeDependencies` would build a route while the tree that owns the
  navigator is still resolving.
- **Identity (D3 §1.2)** — the controller holds the whole `TomIdentity`,
  not just a name, and `author` is a getter that returns the **id**. D11 §1.2
  calls `author` a "free string — a display name, or the GitHub login", and the
  second half settles it: the Issues backend stamps `gh.user.login`, a stable
  handle, so stamping a renameable display name locally would make one person
  two authors depending on which backend a folder used. The settings panel's
  `identity` section is the only place either field is set and the only consumer
  of `displayName`, **by decision** (D3 §1.2): every annotation shows its
  author's id, the user's own included, since Webwork can resolve its own
  display name and nobody else's and a list naming one author and numbering
  the next reads as a defect. The section says so under the field. It edits
  both because the difference is invisible everywhere
  else and a user who renames the wrong one finds out when somebody reads a
  merge view. A refused write is applied and *said*, on the same terms the sync
  group's is — D3 §1.3 permits no plaintext settings copy, so before a P8 key
  exists the identity is live and will not survive a restart.
- **Findings are recorded as well as shown (D3 §7.1)** — the controller takes a
  `TomDiagnostics`, defaulting to `tom_basics`' const discard and bound by the
  composition root. Every transient surface this controller drives had exactly
  one destination and every one of them was a widget that goes away: a §4.1
  finding is a consumed snack bar, an unopenable folder a dismissed dialog, a
  D13 §8 unavailability a consumed snack bar again. All three were correct as
  interfaces and useless as records, and a user who says "it stopped showing my
  annotations" had nothing to attach to a bug report. So both destinations fill
  at the same moment and empty at different ones — `takeNotices` empties the
  queue when the shell has shown them, and nothing empties the log. A migration
  is the case that shows why the two are separable at all: its target's findings
  are **logged but not displayed**, because an operator reading a §5 report does
  not need a folder-shaped notice on top of it, and declining to interrupt is
  not the same as declining to record. `WebworkAiController` takes the same
  port; its payload carries the notice's sentence as a field — every
  transport's reason is already written into it.
- **Container-form conversion (D11 §4.2)** — the second axis of
  `WebworkBackendMigrationPanel`, and a genuinely different question about the
  same folder: §5 asks which backend holds the annotations, §4.2 asks what shape
  that file is. They share a surface because they share a unit and because a
  separate panel would be a second place to look for "where do my annotations
  live". They do not share a shape: a backend switch copies first and retires
  second, so the operator can check it, while a form conversion rewrites one
  file into another and **removes the source in the same act** — the content is
  byte-identical either way, both forms serializing a bucket through the same
  codec, so there is nothing to compare afterwards. It is therefore confirmed
  before it runs, and the confirmation names what will be gone. The converter is
  a **callback** (`convertContainer`), for the reason the store factory is: the
  implementation is over the KDBX layer (`tom_kdbx_store`), behind an entry point seam S26 forbids
  this package to name. Three reasons the control might not be usable are kept
  apart — no converter bound and a backend with no collaboration file are both
  **absent**, while the §4.1 both-present folder is **present and refusing**,
  because that is the one a user can act on. The conversion waits for exactly
  one thing, the store's flush; the teardown that follows it is fire-and-forget
  bookkeeping, since `cancel()` takes effect when it is called and closing a
  broadcast stream releases nothing. A failure re-opens the folder in a
  `finally`, so a converter that throws leaves a live store over the untouched
  source rather than a folder nobody can annotate until they restart.
- **Backend switch (D11 §5)** — `beginMigration` + `WebworkBackendMigrationPanel`,
  offered per **folder** from the Collaboration area's folder header, since the
  folder is the unit §5 switches. Two properties carry the design. The folder
  becomes the target's **at copy time**, not at retirement time: §5 mandates a
  gap between the report and the verdict, and a live folder writes into gaps —
  swapping late would mean the longer an operator verified, the more annotations
  landed in the store they were about to retire. And the migration **writes the
  D3 §1.2 `collaboration` pin itself** (through the host's `persistSettings`),
  because selection reads that pin at every open, so a switch that skipped it
  would be undone by the next launch and resolve the folder back to a store that
  had just been retired; when the pin cannot be written the report says so.
  Retirement is a second, separately confirmed step and leaves the source
  loadable-as-zero rather than destroyed. It is also **retryable**: a
  retirement the transport refused has not happened, so the migration marks
  itself settled *after* the act rather than before — marking it first made a
  failed retirement permanent, with the source unretirable and the migration
  still in the registry.

  A copy **out of GitHub Issues** names its extent (D11 §5, woneqr24 item 7):
  that store holds every annotated section of the repository, so the report
  says so beside the Retire button with the section count, the confirmation
  repeats it, and the retirement is **refused**, naming the count, while the
  copy carried sections none of the folder's open documents hold. The panel
  reads those section ids through its required `heldSections` callback, which
  the shell answers from `WebworkAppState.sectionIdsOpenIn` — when it draws and
  again when retirement runs, since the remedy is to open the folder's other
  documents and come back; abandoning stays open throughout. The report is
  shown per section and kind behind a disclosure, marking the sections no open
  document holds.

  The offer itself survives more than a rebuild. The pending migration lives on
  the controller rather than in the panel, and beyond that it is **rebuilt from
  durable state**: `probeSources` asks every backend the locator can serve,
  except the one serving the folder, whether it still holds annotations, and
  offers the same retirement when one does. Without it, closing the app between
  the report and the verdict left the pin on the target, the source holding a
  full copy and no surface able to retire it — so taking one's time verifying,
  which §5 asks for, was exactly what removed the button. The probe is **not** a
  migration report: that report died with the session, so the surface states the
  sections it measured, keeps "could not ask" distinct from "nothing there",
  refuses the live backend, and withdraws the offer by a fresh read rather than
  by striking its own button. It runs when the panel appears, not on every
  folder open — on the Issues backend it is a paginated repository walk, and an
  interrupted migration is rare where opening a document is not. A GitHub
  Issues source the probe finds carries the same extent line and refusal.

  What a **failure** of any of the three acts says is derived from which act it
  was, because they leave three different states: a failed copy switched
  nothing, a failed conversion left the file as it was, a failed retirement
  leaves both copies. `backend_prose.dart` owns every sentence the surface
  shows; a controller refusal is rendered as its own `message` (not
  `Bad state: …`), and a **backend's** exception — which this package may not
  name (S26) — gets the step's sentence and a pointer to the D3 §7 log, where
  the failure is recorded as structure (`tomFailureFields`: its type and
  what it reports through `TomStructuredFailure`, such as an HTTP status).
  Its raw text is never shown or logged: a sidecar parse error can quote the
  file it failed on. The "Annotations are unavailable" dialog and the §5
  source probe follow the same rule.
- **Annotation panel (D11 §8.1)** — `WebworkSectionAnnotationPanel`, the surface
  the three annotation kinds are authored from, and the **only** one a comment
  can be written from at all. It is titled by the section's headline with
  the add-comment, add-todo and add-appointment buttons beside it, and says
  what a new annotation anchors on in a line of its own beneath them, so
  neither is cut in a side panel. An appointment's time is said as it is
  everywhere (D9 §3.5): in UTC, on the device, and where it was created; one
  made from the panel records the device's offset as its `createdIn`. It lives here rather than in a content package
  because it dispatches over any section type; the D8 §4 todo control and the
  D9 §7 appointment editor are therefore **injected** through
  `WebworkAnnotationEditorRegistry`, exactly as section bodies are through
  `WebworkContentViewRegistry` — the alternative was a second todo form and a
  second appointment form. Every mutation writes through the store *and*
  flushes, because §7.3 makes an undeliverable write a journalled one rather
  than a lost one. Two behaviours are load-bearing and both are refusals to
  tidy: resolving a comment **collapses** it (it stays stored and listed) —
  a resolved thread is drawn behind the disclosure with **all** its replies,
  an open one marked open and counted in the disclosure's title, so no
  comment is ever drawn nowhere — and
  an annotation whose anchor stopped resolving degrades in **presentation
  only** (§7.2, D2 §4.2). A password section takes section-level annotations
  only and never offers its field contents for quoting (D10 §7) — structurally,
  since `webworkSectionPlainText` yields nothing for a password section however
  it is called. The panel **says what an annotation anchors on** (D11 §8.1 as
  amended): the header and the draft name the section or quote the block's
  first line — the same projection the quote inserts — and a listed annotation
  carries a badge for a resolvable block anchor and another for an orphaned
  one; a reply anchors where its thread does. An edit keeps the comment's or
  todo's `author` and records the identity in `editedBy`; a tile shows the
  author, and the editor beside it when they differ (D11 §8.1 rule 7). Whether an anchor is orphaned is
  `webworkSectionHasBlock`'s answer — the one exhaustive per-type predicate the
  editors ask before reporting a block — so a record of a `dataset` section
  anchors, and an annotation on a section that has been deleted stays in the
  store and in the panel with every block anchor shown orphaned. Its lazy thread has **three
  states** a reader can tell apart — loading, could not be fetched (with Retry),
  and arrived-and-empty — and a build never re-asks a refused load
  (woneprpd89). The panel asks the store for its section once
  (`loadSection`), which the GitHub Issues backend needs to find the issue at
  all — without it the panel showed an Issues-backed section as empty. The shell's Collaboration area stacks this panel over the
  read-only folder-wide index, so there is exactly one authoring path. Every
  mutation is undoable **and redoable** on the document's own history, and a
  flush that fails is **reported rather than thrown**: D11 §7.3 keeps what
  happened to an annotation apart from whether it reached the backend, and a
  throw here escaped into the gesture's handler — where, for a reversal, it
  also took the history entry with it, since the undo manager drops an entry
  whose undo throws. A failed send must not cost the act its place in the
  history.
- **AI surface (D13 §5)** — `WebworkAiController` holds the provider the
  composition root injected, because S26 forbids this package to name
  `tom_webwork_ai` or `tom_core_agentic`'s `agent_sdk.dart`; `WebworkAiActionButton` puts the four shipped points (§5.1
  generate, §5.2 todo execution, §5.3 categorize, §5.5 summarize) on the section
  frame bar, which is what §5 literally describes and what `WebworkActivityArea`
  being a closed D4 §2.1 enum forbids being an area. Two kinds of "not offered"
  are kept apart deliberately: an action the §8 gate merely has shut is
  **disabled** and returns when a transport arrives, while an action that can
  never apply is **absent** — a password section drops the whole menu, a type
  that accepts no generated text drops the generate item, and §5.4 semantic
  search is not an enum member at all, so no later edit can flip on a point wave
  1 does not ship. **A run is not a dialog.** `startWebworkAiAction` makes a
  `WebworkAiActionRun` and docks it in its session's tab of the trail view
  (`webworkDockAiRun`; D13 §12.5), opening the panel — or the sheet on a
  phone — so the shell stays usable while it works and a run in another
  session can be started beside it. **The completion streams into the tab** as
  it arrives (`WebworkAiController.start`, D13 §2.1); Apply appears once it has
  ended, because the decision is about the whole answer, and **Cancel, Discard
  or closing the tab cancels a request still in flight**, which is how a
  transport aborts the remote completion (logged as `ai.request.cancelled`,
  never as a failure). Closing the panel or switching tabs does not touch a
  run. Each request is a proposal under core's `AgentPreviewThenApply`, the
  mechanism the agent run uses too: an accepted answer is written inside the
  proposal's group, so it is one undo entry, and a discarded run is a rejected
  proposal that writes nothing. Every write goes
  through the same D2 §2.3 mutation API the in-place editors use, so the
  document's own recorder holds the inverse: a private AI undo path would be
  exactly the second write path seam S8 forbids, and a sink handing the inverse
  back would be the second *reversal* path S8-R forbids. **Context** is built by
  `webworkAssembleAiContext` for every request, over the controller's
  `contextResolver` — D13 §4.2's withholding resolver — so a `$ref` into an open
  document whose AI state is off contributes nothing and is listed as excluded
  in the request's `contextMetadata`. §5.3's vocabulary
  (`webworkCategoryVocabulary`) is the categories of the **open documents in
  the same D11 §4.1 folder**, the focused one included, leaving out any whose AI
  state is off. AI requests are never queued in the D3 §4 offline journal: no
  AI code names it, and a stale generation has no value. A **failed request**
  shows one sentence and never an exception:
  `WebworkAiController.describeFailure` renders a `LlmTransportException`
  as its `message` and anything else as a generic sentence, and the controller
  has already logged the failure to the D3 §7 port as `ai.request.failed` — the
  transport id and kind for a stated failure, only the runtime type for
  anything else, whose text may carry what it was built from. Neither says "AI
  is unavailable": one request failing is not the §8 gate. The §6 affordance
  (`canEmbed`) needs a provider that embeds **and** `ai.semanticSearch` on; no
  wave-1 provider embeds, so it is absent.
- **Undo / redo (D2 §7)** — `WebworkAppState.undo` / `.redo` per document
  locator, surfaced as the icon-bar pair and as a `CallbackShortcuts` layer on
  `WebworkShell` covering both platform spellings (Ctrl-Z / Cmd-Z, and both
  Ctrl-Y and Ctrl/Cmd-Shift-Z for redo). A **collaboration** write joins the
  same history: an annotation is not in the document, so it arrives through
  `WebworkUndoStack.recordAnnotation` as a second producer into the one manager
  rather than through the recorder. One manager because a user reaching for undo
  wants the last thing they did, not the last thing they did *to the document*,
  and two histories would need an ordering between them that neither could see. The buttons are **present but
  disabled** when there is nothing to reverse rather than hidden, so the bar's
  geometry does not shift under the pointer as a document's history grows.
  A body built on an editor package keeps **no history of its own** (D6 §4):
  its undo and redo keys go to a `WebworkHistoryCommandSink`
  (`WebworkAppState.historyFor`, bound on a tab's
  `WebworkContentViewContext.history` and null for an embed and a merge
  pane), which answers through the same `undo` / `redo` calls — so a key
  pressed inside a body is a third way to ask for the one history, not a
  second history, in the standalone shell and hosted in Forge alike
  (`test/woneqrb12_one_history_shell_test.dart`;
  `tom_webwork_forge/test/woneqrb12_forge_one_history_test.dart`).
- **Boards area (D8 §9)** — `WebworkBoardsPanel`, the cross-cutting view: every
  `kanban` section and every todo in the **open set**, not the active document's.
  Grouped by document, filterable through the §5.2 facet vocabulary (status —
  all six, `decision-needed` included — priority, due keyword and category),
  and **read-only** — selecting a row opens its section
  in the active pane and editing stays in the editors that own it. The
  aggregation is `WebworkBoardsOverview` in `tom_webwork_core`, so this file is
  rendering and nothing else. It also hosts the **D9 §5 workspace-level
  calendar view** — every open document's appointments plus the folders' §6.1
  sidecar ones — because §5 assigns that view to a D4 activity area and D8 §9.3
  is the one it lands in. A calendar *section's* editor is deliberately narrower
  (its own body plus the sidecar); the wide index is this panel's. An anchored todo names the section it annotates
  rather than a todo section, because that is what tapping it opens.

  The status, priority and due filters each take the width of their longest
  choice and wrap onto the next line when they do not fit beside one another,
  so no label breaks across two lines; the category filter takes the full
  width below them.

  The category filter offers every effective category of a listed todo's
  section together with its ancestors, and hands the choice to the grammar
  (`todosMatching`), so `docs` lists the todos under `docs/api` and a
  category inherited from a parent section counts.

  Selecting a **board** row is the one path out of this panel into real editing,
  and it crosses two joins nothing in this package can test: the content-view
  registry has to render the board over the document the panel selected from —
  which is routinely *not* the active tab, that being the whole point — and the
  group the board opens on that document has to be the one the shell's
  per-document `WebworkUndoStack` is recording. Both are covered end to end in
  `tom_webwork_app`, because a test that needs the real board needs a package
  this one may not name (S26).
- **The D3 §1.2 `locations` picker** — `showWebworkLocationPicker`, the sheet
  that stands in front of choosing a place: registered locations of every
  storage tier as one list, then one "somewhere else" row per tier the host
  can reach (`WebworkStorageTier` — the desktop roots offer a folder, a
  GitHub repository, a git repository on a server and one on this computer,
  the browser root the two remote ones). After it, `WebworkLocationSteps`
  runs each tier's own way of naming a document or a place — the GitHub
  locator dialog, the git dialog (`showWebworkGitLocatorDialog`, three fields
  validated by the backend's own `TomGitLocator` parser), a host's file
  dialogs behind `WebworkLocalPickers` — once for every root. It lives here because
  both composition roots need it and it is ordinary shell chrome, but it is
  raised by a **lifecycle command** and never by the shell: the registry is
  reached through the settings container, which is what `WebworkShellActions`'
  membership rule puts on the host side.

  It answers a sealed `WebworkLocationPick` or `null`, and a caller must tell
  them apart — `null` is dismissal, `WebworkPickElsewhere` names the tier to
  choose a place in, and `WebworkPickedLocation` means "start there".
  Collapsing a dismissal into "somewhere else" would make Escape open a dialog,
  which is the opposite of what Escape means. The GitHub half of naming a place
  is shared too — `showWebworkGitHubLocatorDialog`, validated by the locator
  parser, `webworkGitHubFolderLocation`, what a document there registers, and
  `showWebworkGitHubPlaceDialog` / `webworkGitHubPlaceLocation`, a repository
  or a folder in one with no document (the Settings area's Add; a document
  name is refused there) — and so is asking for an access token: the storage
  step every open, create and save runs through prompts for a missing or
  refused token and keeps it through `WebworkAppState.tokens`, the
  `TomTokenKeeper` the root binds. A root whose credential lives for the
  session binds a `TomSignIn` instead (`tom_reusable_ui`'s credentials
  component, as are the token dialog and `withTomTokenFlow`): a keeper over
  the root's own, plus the host it signs into and a note on how long the
  token lasts, which `WebworkAppState` takes as `tokens` when no other keeper
  is given — so the status line's **Sign in** item, the storage prompt and the
  Settings area's Tokens section keep a token through one object.

  Forgetting a row is D3 §6's **"Forget this repo/location"**, a confirmed
  action: the host's `onForget` runs `runWebworkForgetLocation`, which surveys
  what the device keeps for the location (core's
  `TomLocationForgetting`), asks — Keep is the default — and scrubs the
  `locations` entry, the remembered document keys inside it, its cache blobs
  and `meta/`, and its journal entries. While the offline journal holds
  changes for the location that never reached the remote, the dialog lists
  their documents and the action reads "Forget and discard N changes". The row
  goes once the host answers that the location was forgotten, not when a
  settings write returns — on a build that persists nothing nothing ever
  returns. The row says *Forget* and not *Delete*: nothing stored at the
  location is touched (WONEQR36-B25, -B26).

- **The protected clipboard (D3 §6)** — `WebworkAppState.protectedClipboard`,
  `tom_basics`' `TomProtectedClipboard` bound to the `preferences` group's
  `clipboardClearSeconds` (30 s by default). It is the only way a protected
  value — a password, a token, a key — reaches the clipboard; it clears the
  value after the delay, only while the clipboard still holds it, and once more
  when the app state is disposed. The root binds the port
  (`clipboardPort:`): the default, `tom_reusable_ui`'s
  `TomFlutterClipboardPort`, places plain text and recognises its value by
  comparing text; the desktop roots bind `tom_webwork_desktop`'s
  `webworkDesktopClipboardPort`, the concealed one. The D10 password body's copy
  buttons (`tom_webwork_passwords`, woneqrc3) are its consumers; no shell
  surface copies a protected value any other way (WONEQR36-B27). The service
  reports its state (`states`, `state`), and the status line's
  `WebworkClipboardClearChip` counts the pending clear down from it (D10 §5)
  — the value itself is in neither (WONEQRC3-C1, -C2).

- **Print / export and copy-with-formatting (D5 §7/§8)** — `runWebworkPrint`
  with the W17 dialog (scope, target, three chrome switches) and
  `runWebworkCopyWithFormatting`. Both reachable from the icon bar *and* from
  the Explorer row's context menu, which acts on **that node** rather than on
  the active tab — §8 calls printing "invokable at any node of the tree", and a
  flow that ignored the id would print the whole handbook while passing every
  assertion that only checked whether something was printed.

  The dialog **decides nothing about content**. Scope, target and chrome go
  straight to `webworkRenderPrint`; which children travel with the page, how a
  sheet projects, whether a password section appears are all already settled by
  the §7 visitor. The password exclusion in particular is *not* filtered here
  (S9): two exclusion rules is one rule nobody checks.

  Two further properties are load-bearing. The target list is what the **host**
  can reach (S22), read from core's `WebworkExportBackendAvailability.forPrint`
  rather than decided here — a build with neither a printer nor a file writer
  shows a notice giving the report's reasons instead of an empty dialog, because an option that is present and
  permanently dead teaches nothing about when it would work. And the clipboard's
  two flavors go over in **one call taking both**: a clipboard is
  last-writer-wins, so two placements are a race whose loser is whichever flavor
  the paste target prefers. A host that can only manage one reports
  `plainTextOnly` and the flow says so, an unformatted paste being otherwise
  indistinguishable from the feature being broken.

  Both leave the §3.1 reduced phone row. The row's rule is that a button
  leaves when the phone offers the same action somewhere **anchored**, and the
  long-press menu is anchored to the tree. The §3.2 overlay cluster is not —
  the user drags it to any corner — so `New`, which the cluster also carries,
  stays in the row, and so does `Save`. The icon bar itself scrolls rather than
  overflowing: it has grown three times, and "which button leaves" is the wrong
  question to have to answer about a desktop row rendered narrow.
- **Letting go of a store or a subscription** — one rule, shared with the
  sync layer in core: a subscription's `cancel()` is **never awaited**; a
  store's `dispose()` and a broadcast controller's `close()` are. A cancel
  takes effect when it is called, and on a widget test's clock the future it
  returns does not complete — a flow that awaited one stopped where it stood
  while `pumpAndSettle` returned as though it had finished. Every stream
  controller in the shell's reach is a broadcast one.
  `woneprpd20_store_release_test.dart` drives release, migration, retirement
  and the sync teardown on the test clock; a static test in `tom_webwork_core`
  refuses an awaited cancel.
- **One `webwork.*` action table (D12 §3.3 / §4.1)** — `webworkActions`
  (`src/actions/action_table.dart`) is every command a document offers beyond
  the standard editing set, in both hosts: the Structure group
  (`webwork.extract`, `webwork.inline`, `webwork.insertReference`),
  `webwork.newSection` (a section of a chosen type appended to a container;
  `password` is listed but disabled in every document in wave 1 — outside
  KDBX with D10 §3's explainer, inside KDBX with the read-only reason
  `webworkPasswordReadOnly`), `webwork.annotate` (the D11 §8
  panel as a dialog), `webwork.toggleFold` (the Explorer row), the six
  `webwork.sheet.*` row and column commands, `webwork.board.moveCard` and
  `webwork.calendar.addAppointment`. Each `WebworkAction` has an id, a label,
  an icon, the focus kinds it applies at, a predicate answering why it is
  unavailable (`webworkExtractUnavailable` and its siblings, written once) and
  a `run` over `WebworkAppState`. An action whose work only a body can do —
  a board's move, a calendar's new appointment — is **performed by the body**,
  which registers it with its focus report; `invoke` prefers that.

  The **focus** (`WebworkActionFocus.of`) is where the user is: the Explorer
  row last tapped or right-clicked (`setTreeFocus`; a pointer back in the
  editor pane clears it), otherwise the active tab and the unit its body
  reported through `WebworkContentViewContext.onActionFocus` — the grid's
  current cell (A1 until one is chosen), the board's card, nothing finer for a
  calendar or a text body. Both hosts render the same panes, so the same
  reports reach both.

  The standalone surfaces **render from the table**: the icon bar's Structure
  group (`webwork-action-<id>`, present-but-disabled with the reason as the
  tooltip) and the §3.1 phone row's overflow menu; the section frame's
  overflow menu (every other action applying at the tab's focus, then the
  body's own commands); the Explorer row menu (`webwork-tree-<id>`); the
  grid's cell menu and the board's card menu (`webwork-card-<id>`). Forge
  generates its `ForgeAction`s, shortcuts and context menus from the same
  list (see `tom_webwork_forge`).

  What belongs to a host is **named**, not missing: `webworkHostActions` lists
  new/open/save/save as/save all, undo/redo, print, copy with formatting, the
  iCalendar files, merge conflicts, split and the source toggle, each with the
  hosts that offer it and why; the icon bar draws those buttons with the
  table's label and icon.

  The Structure flows need no host: each writes to a document that is already
  open. Run from a tree row they first make that row's section the active
  tab.

  `runWebworkEmbedSection` is the same flow for a body that asks on its own
  behalf (D6 §3.2): the text editor's "Embed section…" reaches it through
  `WebworkContentViewContext.onEmbedSection`, naming its section and the block
  to place the embed after. The picker then puts no "embedded or sub-section"
  question.

  A button that does not apply is **disabled with the reason as its tooltip**
  — a section with no reference has nothing to inline, a password section is
  never extracted from, a board sends the reader to the card's own "Promote to
  section". The dialogs decide nothing about content: what may be selected,
  what it may become and why a pair is withheld all come from core, so a dialog
  cannot offer what the operation would refuse on principle. A refusal that
  depends on the content — an undated block sent to a calendar — is shown with
  its reason and the units it is about, and nothing is changed.

  **Annotations follow** (D5 §1.1, §3.1). Extract runs the extraction and
  core's `webworkFollowExtraction` inside the document's
  `WebworkUndoStack.group`, so a comment on a moved block moves with it and one
  Undo returns block and comment; Inline runs `webworkFollowInline` the same
  way when it deletes the part. A store that refuses a move is reported
  (`annotation.follow`, through the history's failure surface — the folder's
  notice queue) and the extraction stands; the annotations not moved stay where
  they were.

  The extract dialog opens on the block, item, appointment or cell the
  section's editor last reported. The inline dialog states who else references
  the part among the open documents, and always says that documents which are
  not open cannot be checked; a shared part is offered as a **copy** and never
  as a move. The section picker (`showWebworkSectionPicker`) lists the
  sections of every open document — a KDBX document's password sections
  included, which any document may reference (D10 §3.4) — filters by headline, shows a pick that
  would close a cycle as unavailable with the cycle named, and opens a
  document that is not open before any of its sections can be chosen. A pick
  in another document is recorded **relative to the holding document**
  (`webworkRelativeLocator`), never as the folder this workspace opened it
  from. With `sheetsOnly` it is D7 §2.3's formula-reference pick ("Reference
  a sheet"): only spreadsheet sections are listed and none is refused for a
  cycle, because a formula reads a value rather than transcluding — two
  sheets reading each other is D7 §4.3's `#CYCLE!`. The render scope hands it
  to a sheet as `pickSheetReference`.
- **iCalendar import / export (D9 §6.2)** — `runWebworkICalendarImport` and
  `runWebworkICalendarExport`, both driven from the icon bar and appearing
  **with** a section they apply to rather than sitting permanently disabled:
  the import with a calendar section, the export with a calendar section or a
  task list. The host
  contributes one function each — a source and a destination — because reaching
  a file is the only part of either the shell cannot do. The two are
  deliberately not symmetric: the import reviews before it applies, because
  `decode` reinterprets a foreign file and has something to report, while
  `encode` is a lossless writer of our own model and has nothing. What the
  export asks instead is the one decision it genuinely has: how much to write.
  `webworkICalExportScopesFor` says what a section can offer — a calendar its
  own body, the calendar view `WebworkEventIndex` aggregates, or the whole
  document; a task list its own items as `VTODO`s, or the whole document — and
  is total over the section types. The narrowest scope is the default and the
  one that round-trips. The import **honours `X-WEBWORK-SECTION`**: it hands
  the plan the folder's annotation store, lists any anchor it cannot honour in
  the review, applies the document and annotation halves as one history
  entry, and then **opens the section the tasks were written into**. The
  review groups the report by kind (`webworkICalWarningKindLabel`), including
  the components it skipped because the model cannot hold them and the
  `RECURRENCE-ID` overrides it imported as standalone appointments beside
  their series.
- **Settings storage (D3 §1.3/§1.4)** — `WebworkSettingsStorageStatus`, set by
  the composition root once it has tried to open the settings container, and
  `WebworkSettingsStorageBanner`, which the Settings area leads with whenever
  edits there cannot be kept: no key yet, key unavailable, not kept by this
  build (the browser), locked, or unreadable — each said differently, because
  what follows differs. A locked container offers the confirmed start-fresh
  the root supplies, which keeps the old file beside the new one unless the
  user declines; afterwards the banner says where the old file went. **Key
  unavailable** (woneqrb9) is the device's secret store not answering the
  D3 §1.4 bootstrap: the banner says the store could not be reached, that
  settings edited this session are not saved and a remembered key is kept
  only until Webwork closes, and that documents are unaffected, and it
  carries a "Try again" (`webwork-settings-retry-key`) that runs the root's
  `onRetry` and adopts the state it answers — writable when the store now
  answers and the key opens the file, locked or unreadable when the store
  answers but the container does not, unchanged (said in a snack bar) when
  the store still cannot be asked. `retrying` disables the button while one
  is in flight. WONEQRB9-9/10.
- **Diagnostics (D3 §7.1)** — `WebworkDiagnosticsLog`, a port saying where
  this build's rolling log is, whether it stopped and at what level it keeps
  lines, with a request to reveal it and one to set the level. The Settings
  area's Diagnostics section offers the level (`info` by default, `debug` for
  troubleshooting); a level applies at once, and the section says when it could
  not also be recorded for the next start. Null when the build keeps none, which is the
  browser's truthful answer — a rolling file is not a thing a tab has — and the
  Settings area's Diagnostics section is then **absent** rather than offering
  to reveal a file that cannot exist. Deliberately not a member of
  `WebworkShellActions`: everything there is a command the chrome invokes with
  a `BuildContext`, and folding this in would have meant every widget-test fake
  implementing three members about a log it has nothing to do with, since
  `implements` inherits no bodies and a default would have bought nothing.
- **Scripting (D32, D33 §5)** — a run is handed the **spliced** source (D33
  §6.3): the script sections extracted out of a script are put back in place
  before the host compiles, so extraction does not change what runs. A
  splice that cannot be made — a script that embeds itself — is a refusal
  with the reason, not a run of half a program, and a frame comes back
  counted in the section its line was written in. `WebworkScriptController`
  holds a `WebworkScriptHost`, the **core port**, so the shell runs scripts without
  naming `tom_webwork_scripts` or an interpreter (S26, arc §5 rule 4); the
  composition root builds the host and **owns its teardown**, because it holds
  a resident worker isolate and nothing else in the process knows about it. The
  controller is non-null and unavailable by default, for the reason the AI one
  is — but a false gate here means something different: D32 §1.2 makes it "no
  host is linked", the S25 capability seam, so the §5.1 Run affordance is
  **absent** rather than disabled. The other gate is the opposite kind: §5.1
  disables Run when `language` is not `dart`, because that is a body field the
  user can change, and one predicate (`cannotRunReason`) is read by both the
  menu's tooltip and the method's refusal so the two cannot disagree. A second
  run is **refused with a notice, never queued** (§5.5). Run state is **device
  state** (§5.4): held here per document and section, never written to a
  document, never dirtying one, dropped when the document leaves the open set —
  and a run whose tab closed mid-flight is not restored when its answer
  arrives. The §5.4 **transcript** is held here too, live: the controller passes the host a per-run sink and appends each line as it arrives, so the panel shows what a run is printing *while it is printing* — which is the situation a person is in when they reach for one. The output block is therefore the one part of the panel body not gated on there being a verdict, and the pane is **bounded and scrolled**, sticking to the bottom only while the reader is already there. Both ceilings are stated rather than silent: the worker's line cap and the widget's own. The §3.7 **degraded editor** (`WebworkScriptSectionBody`) lives here
  too, which is the one body that does not live with its type: C9 has no
  Flutter package and cannot have one, since `tom_webwork_scripts` is plain Dart
  so a run can happen in a worker isolate. It writes every keystroke through the
  D2 §2.3 API and reconciles when the body changes underneath it, so an undo, a
  merge or a script is visible rather than merely applied.
- **Script result panel (D33 §5.4)** — `WebworkScriptResultPresentation`
  (what to say) and `WebworkScriptResultPanel` (the widget), built by
  `WebworkScriptSectionBody` **below the editor**, and only where that body is
  the section's **own live editor**. One predicate gates the panel and §5.1's
  keyboard shortcut together, because the shortcut mis-fires for the reasons
  the panel mis-reports: an *embed* carries the rooting document, so a
  cross-document one would file (and start) runs under the host's locator, and
  a *read-only* body is the D5 §5 merge pane, where three historical versions
  of one section would each show the same live verdict. The collapse flag is
  **device state on the controller**, not in the widget's `State`: D4 §3.1 lets
  a tab be dragged between panes, which re-parents the subtree, so a panel the
  user had collapsed would spring open because they moved the tab. Beside the
  run state it annotates it also has one lifetime rather than two — both are
  dropped when the document leaves the open set, per document rather than per
  tab, since a section may be open in two panes and one closing does not end
  its run. Collapsing hides the body and keeps the headline, a collapsed panel
  still saying how the run ended. It is the *body* that builds it rather than the section frame, because
  the frame dispatches over every section type and a `script` case in it would
  be the parallel `switch` the content-view registry exists to retire — and
  because it makes the §5.4 **jump** a direct call between two halves of one
  widget. A jump routed through the controller has to be *addressed*, and
  addressing it needs the document's locator, which is null in every context
  with no shell around it: the editor would have ignored the jump with no
  diagnosis. The one jump that *is* routed is the D33 §6.3 one: a frame inside
  a spliced section names that section, so it opens as its own tab and its body
  takes a reveal the controller holds for it (`requestReveal` / `takeReveal`)
  and puts the caret on the section's own line; with no shell to open a tab,
  the jump lands on the marker in the host instead. The frame list renders only when the failure has positions, which
  is only a parse failure; a frame is offered as a **button** only where there
  is an editor to move, so a read-only body shows the same rows with no
  handler. Four behaviours are load-bearing. A section that has never been run renders **nothing**, not an
  idle card — §5.4 puts this inside every script section's frame, and a
  permanently present card costs each of them a block of vertical space to say
  that nothing has happened. A run in flight keeps the panel but **drops the
  previous verdict**, so the old outcome is not attributed to the run now going.
  And the D32 §4.3.2 narrowing notice appears **only when the document withheld
  something** — the sentence is minted in `tom_webwork_core` by
  `webworkDocumentNarrowingSummary` and shown unedited, at info level with an
  info icon rather than a warning one (D-D32-5: withholding a path is a choice
  the document's author made, not a fault), and an always-present empty row
  would be the one row §4.3.2 requires the eye to catch and the one the eye
  would learn to skip.
- **Keys (P8)** — `WebworkKeyController`: the *flow* around a key (hydrate,
  prompt, remember, forget), over a `TomKeyStore` the composition root
  supplies. The **port itself is not here** — `TomKeyStore`,
  `TomKeyMaterial` and `TomKeyRegistry` live in `tom_core_storage`'s `settings.dart`, because the D3 §1.2 `keys` group is read by things with
  no widget tree: the §1.4 bootstrap runs before any UI exists, and a sync loop
  opens a container with no prompt available. The shell keeps what genuinely
  needs a shell, and **names no KDBX type**: the controller is typed on the
  registry port, and whether a build binds the KDBX provider or the in-memory
  registry is its root's decision. For the same reason
  `WebworkLifecycleController` registers no codec of its own — a root that
  opens encrypted documents passes the KDBX codec in `codecs`, and one that
  does not gets an encrypted locator refused by name.

  The controller holds **two** providers, because P8 gives documents and
  collaboration sidecars independent default keys. The collaboration one
  inherits the document default whenever no collaboration key is configured, so
  splitting the scopes cannot make an existing single-key setup stop opening its
  sidecars. Per-file overrides go into both — a locator names exactly one file,
  so there is no ambiguity about which scope the answer belongs to. The store is
  **late-bound** (`keys.store = …`) rather than final, because the `keys` group
  lives *inside* the settings container: a launch starts on an in-session store,
  which is the truthful state, and adopts the persisted one once the container
  has been opened.

Settings reach the shell through a **callback**, not a store the shell owns,
because D3 §1.1 makes the settings location a deployment decision.

The settings **panel** is an open registry on the same terms the settings
container is (seam S23): a group's section is the only place in the shell that
knows the group exists, so adding a group is adding a widget to one list and
never an edit to the panel's plumbing. Wave 1 ships five — `identity`,
`preferences`, `sync`, `collaboration` and `ai`.

The `sync` section carries a collapsed **rate-limit backoff** block — the
throttle and block waits and their spread, used when GitHub refuses without
saying for how long. It is exposed rather than left to the settings file because
that file is an encrypted KDBX container nobody hand-edits, so "file-only" would
mean "unreachable" for exactly the person who needs it. The control guards
itself instead: it says in words that shorter waits usually earn longer blocks,
refuses a block wait shorter than the throttle wait with the reason, and offers
the measured defaults as one button.

Before a target is synced the section says what syncing a **plaintext
bundle** means (D28 §10): "anyone who can read the repository can read it".
Sync encrypts nothing, so the sentence is shown for the bundle forms and never
for a `.webwork.kdbx` container, whose stored bytes are ciphertext — on each
open document's row, and live under the targets field while a target is typed,
so it is on screen before the target is submitted. A target that is a bare
prefix names no document form and gets no sentence, since nothing true can be
said about it (`webworkIsPlaintextSyncTarget`, `webworkPlaintextSyncStatement`).

The `preferences` section is the one group that writes through **no feature
controller**. Every other section reaches the controller that *uses* the value;
this group's consumer is the composition **root**, which applies the theme to
the `MaterialApp` above the shell. `WebworkPreferencesController` is therefore a
meeting point rather than a home for behaviour: the root adopts what it read and
listens for changes, the section applies what the user chose. Both halves of
that split matter — `adopt` never writes, because hydrating through the
persisting path would author a settings revision on every launch (and on a
shared location, a conflict) for a user who never opened the panel; and `apply`
keeps the value even when the write is refused, because a theme the user just
picked should change the screen whether or not there is anywhere to remember it.
The theme applies on selection rather than on an Apply press, a theme's effect
being its own feedback, while the categories field keeps a button — a half-typed
list is not a thing to commit per keystroke — and is echoed back canonicalized,
since D1 §5.1 treats those as a set and showing the typed order would teach the
user that the order is information.

The `ai` section is also the case that shows what *absence* is for. It needs a
hosted transport to discover VS Code windows for, so a build without one — the
browser root — shows **no section at all** rather than a picker that could never
act. What it offers is the identities currently answering, never a typed name,
because a window reports the basename of its open `.code-workspace` without the
extension and that is routinely not the folder name a user would guess. A pin
whose workspace is not answering right now is **kept and named as stale**:
settings are edited with the editor closed as a matter of course, and erasing a
correct configuration for being momentarily unverifiable is worse than the
tidiness — the failure would otherwise arrive later as `unreachable`, which
reads as "the editor is not running". Two windows on one workspace contribute
**one** row, since a pin selects a workspace and cannot tell them apart.

### A page in the editing area (D4 §5 / W15)

Settings is a page, not a side panel. Choosing the Settings activity calls
`WebworkWorkspaceController.openSettings`, which reveals the window's one
**Settings tab** (`WebworkSettingsTab`, a pane tab like a section, file or view
tab) or adds it to the active pane; the layout remembers it
(`WebworkSettingsTabLayout`). The page lays its sections out in two columns
from `WebworkSettingsPanel.twoColumnsFrom` (900 lp) and in one below, and a
field's help text wraps rather than being cut. Its tab labels scroll sideways
when they do not both fit.

The side panel — and on the phone the drawer's Settings tab — shows the page's
table of contents, `WebworkSettingsContents`: each tab and its sections.
Choosing an entry opens the page and asks `WebworkAppState.settingsNavigator`
(a `WebworkSettingsNavigator`) to switch to that tab and scroll to the
section; on the phone it also closes the drawer, and the page fills the
screen, since the phone body draws any pane tab through `webworkPaneTabBody`.

`WebworkSettingsPanel` is two tabs, one per D3 §1.1 scope, each an open
registry of sections:

- **This device** — the file it edits (`WebworkAppState.device`, a
  `WebworkDeviceSettingsController`; a build with no device file says that
  nothing on the tab is kept), **Appearance** (a device theme that overrides
  the synced one), **Cache**, **Kept for each location** (D3 §6's forget),
  **Layout** (the reset), **Logs** and **Formula evaluation**.
- **My settings** — the storage banner, Identity, Preferences, **Locations**,
  **Tokens**, **Keys**, Sync, Collaboration, AI, Scripting, Agent tools. It
  opens first.

Every heading is a `WebworkSettingsHeading`, which reads the scope from the
tab's `WebworkSettingsScopeTag` and labels the section "this device" or
"synced"; a section does not know which tab it is on. A device value
shadowing a user value carries `WebworkSettingsOverrideBadge` on both fields —
today the device theme (`appearanceThemeMode`) over the synced
`preferences.themeMode`. The root applies
`device.effectiveTheme(preferences.themeMode)`.

**Locations** are listed on both tabs and forgotten through the host's one
`WebworkLocationBrowser.forgetLocation`, which runs `runWebworkForgetLocation`
— the same scrub the `locations` picker uses. The group is **edited** on "My
settings" (W15's ⊕ ✎ ×): *Add…* runs the host's `WebworkLocationPicker` — the
place picker New and Open use, stopped at the place; the desktop root offers
a folder or a GitHub repository, the browser root a repository alone — then
`showWebworkLocationNameDialog`, prefilled with the name the host gave the
place; *Rename* on a row is the same dialog. Both write through
`WebworkLocationBrowser.registerLocation` (keyed by locator) and tell the
shell through `locationsChanged`, so the Explorer's LOCATIONS and the picker
show the result at once. Add is offered only where the bound actions are a
`WebworkLocationPicker`; a write the registry did not persist shows "Applied,
but not saved". **Tokens** come through `TomTokenKeeper` (`listTokens`,
`storeToken`, `revokeToken`; a `TomTokenListing` names host and account
and cannot carry a secret), are shown masked, replaced through an empty
`showTomTokenDialog` and revoked after a question. **Keys** lists
`WebworkKeyController.inventory()` — the *shape* (`WebworkKeyShape`) of the
document default, the D11 §2.3 collaboration default and each file's own key:
whether it is set, and the key file it names, if any — and edits all three
through `TomKeyFields`, the fields the W10/W11/W14 key dialogs share: a
passphrase (typed twice), a key file through the host's `TomKeyFilePicker`,
or both, with no "remember" row (what is set here is kept by definition). A
key file is stored as its path (D3 §1.3) and a row names the file, never its
location or a value. Where no picker is bound only the passphrase is offered.
Either default and any per-file key can be removed. No token or key value is
ever displayed. Keys is absent on a build with no KDBX codec, Tokens without a
keeper, Locations on a host that keeps none.

The **layout reset** is `WebworkLayoutPersistence.reset()`: the live
arrangement goes back to the defaults (`WebworkWorkspaceController.resetLayout`
— one pane keeping every tab, nothing closed) and the root's `clear` removes
the four layout keys from the device file.

The **cache** section (`WebworkCacheSettingsSection`) is device settings, like
the diagnostics one, and shows where the cache is kept when the root names it
(`WebworkCacheController.location`): the D3 §3.1 limit in MiB, the D3 §3.2 "Encrypt cached
files" switch, what the cache holds now, and a button that empties it. It
reads and writes through `WebworkCacheController`, whose `persist`, `clear` and
`heldBytes` callbacks the composition root binds — the cache's medium, its key
and the device file are the root's. It is absent when `WebworkAppState.cache`
is null, which is a build that keeps no cache on disk.

## Readable colours in both themes (D4 §1.2)

Every body draws its colours from the theme's colour scheme. Secondary text is
`onSurfaceVariant`, never `outline`, which the scheme intends for borders and
which reads below 4.5:1 as text. A colour that carries meaning the scheme has
no role for — a priority's orange, a syntax hue — goes through
`tom_reusable_ui`'s `tomReadableOn(colour, background)`, which keeps the hue and moves only
its lightness until it reaches WCAG AA (4.5:1, or a `ratio` of 3 for icons and
large text). `tomTintedChip(hue, surface)` gives a badge its tinted
background, a readable foreground and a border from one hue;
`tomContrastRatio` is the WCAG ratio both use. The desktop root's golden
harness checks every shot against the same rule.

Both themes (`webworkLightTheme`, `webworkDarkTheme`) name the faces text
falls back to — the symbol faces Apple Symbols, Noto Sans Symbols 2, Segoe UI
Symbol, then the emoji faces Apple Color Emoji, Noto Color Emoji, Segoe UI
Emoji — so the glyphs the body font lacks (the Explorer's `⧉` `↗` `↻` badges,
the editor's `●` `◯` `□` bullets, the AI trail's `🚀` `🧠` `🔧` headings) come
from a symbol face, then an emoji face, wherever one exists.

`WebworkAppState.clock` is the one "now" and the one frame a day is read in
for the calendar surfaces: the calendar body, the appointment editor and the
annotation panel's appointment rows. It is `CalendarClock.system` — the
device's clock and zone — unless a host or a test supplies another.

## The script editor seam (D33 §3)

A `script` section's body mounts the analyzer-backed editor a composition root
supplies (`WebworkAppState.scriptSourceEditor`, a `WebworkScriptSourceEditor`),
and keeps the §3.7 plain editor where none is supplied, or where the one
supplied declines, throws while opening, or reports itself unavailable. The
shell names no editor package. The body keeps everything but the surface — the
per-keystroke write through the mutation API, reconciliation when the document
changes underneath, the §5.1 shortcut, the §5.4 panel and its jump — so each
holds over either surface. Diagnostics appear in a strip that says they are
advisory. Nothing on the run path reads them, because they are computed from
the section's own source and are wrong for any name a spliced section supplies.

## The AI trail (D13 §12.5)

The trail's widgets and controller are `tom_reusable_ui`'s (`lib/src/trail/`);
this package places them, binds them and docks its runs in them.
`TomAiTrailController`, on `WebworkAppState.aiTrail`, holds the panel's
state and reads the AI sessions' consolidated trails (`LlmTrails` of
`tom_llm`), which the composition root hands in; the app state binds its
`showNotice` to the shell's notice queue. A root with no AI transport hands in none,
and then the panel, its splitter, its status-line chip and its row in Settings
are all absent.

- **Where it is.** On the desktop, `TomAiTrailPanel` is docked below the
  editing area across every pane, under a splitter. On the phone the trail is a
  bottom sheet (`showTomAiTrailSheet`). `TomAiTrailChip` in the status
  line counts the running sessions and opens either.
- **What it keeps.** Its open state and height are the device key
  `aiTrailPanel`, written once a splitter drag ends and cleared by *Reset pane
  layout*. Whether a starting run opens it is `aiTrailAutoOpen`, set under This
  device. The root binds both writers; `adopt` takes what was read without
  writing it back.
- **What it shows.** An All tab and one tab per session, running ones marked
  and ones whose run waits for a decision marked differently. A run started
  from the shell (`TomDockedAiRun`) is drawn in its session's tab above
  the trail, its view scrolling and its buttons always in reach; the All tab
  lists every such run with where it is, and selecting one opens its tab. A
  session holds one run at a time: starting a second in a busy session is
  refused with a notice naming the way out (`dock`), while runs in different
  sessions proceed together. A build with no trail manager still gains the
  panel once a run is docked. Closing a tab discards its run and clears that
  session's trail in memory; it touches no file. The
  entries are core's fold (`llmTrailEntries`):
  - a run header with the instruction;
  - thinking, collapsed and dimmed;
  - the answer as Markdown (`TomTrailMarkdown`, over `package:markdown`);
  - each tool call as a card with its arguments, status and result;
  - notices, and a run summary of model, duration, tokens and cost.

  The panel also has a filter by entry kind, *Copy* and *Copy all*, and
  auto-scroll that stops while the reader has scrolled up. A record can
  arrive while a frame is being built — closing a tab cancels its run while
  the tab row rebuilds — so the controller tells the panel after that frame,
  once (`tomRunAfterBuild`), rather than marking widgets dirty in a locked
  tree.
- **The header** names where a session's trail file is written, from the
  `TomAiTrailFileStatus` the root returns through `trailFileFor`. Without
  one it says the trail is kept in memory. For a memory-only session it offers
  the switch that keeps the trail on disk, after a warning naming the file.
- **Encrypted runs.** `webworkDrawsOnEncryptedDocument` decides, at both
  request sites, whether a request draws on a `.webwork.kdbx` document: the
  focus document, a section of the context, or — for an agent run, whose tools
  reach every open document — any open one. The request carries the answer as
  `drawsOnEncryptedDocument`, and the trail writer keeps such a run in memory.
- **Where the files go** is shown under This device → AI trail
  (`TomAiTrailController.directory`), which also moves them
  (`applyDirectory`, bound by the root).
- **Sessions of the user's own** (D13 §12.8). *New session* in the tab row
  creates one beside `default` and `chat`: an internal session, or a quest
  session bound to a folder chosen from `questFolders` — the quest folders
  under the Workspace roots, bound by a root that has a Workspace area. Each
  tab's menu says whether AI actions and the agent run there, and renames or
  removes a session the user made. The sessions are core's
  `LlmSessionRegistry` (`registry`), kept by the root in the device key
  `aiSessions`. Both request sites put the chosen session on the request
  (`LlmRequest.sessionId`); the agent run's picker chooses it — moving
  the run to that session's tab — and an action run says which it is.

## Agent runs (D35 §7.4)

The AI menu's **Ask the agent…** appears only when the provider reports
`canUseTools` and `agentTools.enabled` is on (`WebworkAiController.canUseAgentTools`).
It is absent otherwise, never a control that fails. `startWebworkAgentRun`
docks a `WebworkDockedAgentRun` in the agent's session tab, which takes an
instruction there and, when the user ticks the script box, asks for the §5.2
grant.
It offers every open document to the agent (`webworkAgentBindingFor`), with
the context's withholding resolver set to `WebworkAiController.agentContextResolver`
— the D13 §4.2 resolver the prompt is assembled through, with
`agentTools.enabled` conjoined (`agentSwitchFor`) — so a document with AI off
is neither listed nor searched, and a call naming it is `E_AI_DISABLED`. It
runs through core's `AgentRun` — a
proposal under the same `AgentPreviewThenApply` the §5 actions use, with the
same `webworkAssembleAiContext` context. The user sees the changes in place and
the list of tool calls, and chooses **Keep changes** (one undo entry per
document written) or **Discard** (nothing kept). A run with a refused call is
never offered for keeping; the tab names the step. While the user decides,
the tab also shows the run's dry run (D31 §3.2): how many of the calls a
replay from where the agent started would refuse, and, under each such call,
the refusal — a call that ran a script is marked as not checked. While the
model works
the tab offers **Cancel**, and closing the tab is the same act: the provider
request stops and the run's open groups roll back, as for a refused step,
logged as `ai.request.cancelled` rather than as a failure. Both wave-1 transports
report `canUseTools`, so the action is present on either.

## The agent audit trail (D35 §6)

`WebworkAppState.audit` holds the trail for this process. A composition root
passes in the persisted one, and the script controller appends a script's agent
tool calls to it. Its retention follows the `agentTools` setting, however that
setting arrived. `WebworkAuditViewer`, opened from the Agent tools section of
the settings panel, lists the record newest first and updates live. It filters
by invocation, document and outcome, and shows operations, ids, reasons and
sizes — never content, which the trail does not hold.

## Letting an agent run a script (D35 §5)

`showWebworkScriptExecutionGrant` is the one place script execution is granted
to an agent: a dialog **every time**, showing the D35 §5.4 residual-risk
statement, which answers a granted invocation or null. There is no remembered
answer and no settings switch, because consent is per invocation.
`WebworkAiController.mintInvocation` answers the ordinary, ungranted
invocation, under the current budgets.

The settings panel's **Scripting** section, present only when a script host is
linked, edits the D3 §1.2 `scripting` group: one block per profile, showing its
built-in defaults and offering only to withhold. A capability a profile lacks
is shown disabled with the reason, and a run can be shortened but not
lengthened. It is applied through `WebworkScriptController.applySettings`,
effective at once, persisted by the root, and a refused write is said.

The settings panel's **Agent tools** section edits the `agentTools` group: the
master switch (**Let an agent work on documents**), the default scope (**Agents
may change documents** — off mints read-only invocations — and **Kinds of
section an agent may work on**, one chip per type a scope can name, read by D31
gate 3; ticking every kind stores no restriction, and the last kind left cannot
be unticked), the budgets (the
most changes per run, and the longest run) and the audit retention, and states
the same residual-risk sentence. The budgets appear only when a script host is
linked, since with nothing that can run a script a budget governs nothing; the
rest is always there, because the switch is how the surface is turned back on.

The user documentation for the agent is `doc/agent_tools.md`. It quotes the
§5.4 statement word for word between `residual-risk` markers, and a test holds
the quote equal to `webworkAgentResidualRiskStatement`.

## The rich-text toolbar (D6 §4)

`WebworkFormattingGroup` is the third group of the icon bar and the only
formatting UI in the product. It commands the rich-text body of the active tab
through a seam, because the shell may not name the package that implements
one:

- `WebworkRichTextCommand` — the closed command set: toggle a mark, set a
  link, set a text or background colour, set a block (paragraph, heading 1–6,
  quote, the three lists, code block), indent, outdent, insert a divider,
  insert a page break. A code block's `language` is not a command: it is an
  attribute of one block, chosen on the block, where a command acts on a
  selection.
- `WebworkRichTextCommandSink` — what a body implements. It reports what the
  selection is, so a control shows itself as on, and performs a command.
- `WebworkContentViewContext.onRichTextBody` — how a body hands its sink over.
  Wired for a tab's rendering only, as block selection is.
- `WebworkRichTextFocus` — which body is commanded: the active tab's, and no
  other.

With no body registered the group is disabled, not absent. Losing focus does
not withdraw a body. On the phone the row has one Formatting button, which
opens the same group as a sheet (`showWebworkFormattingSheet`).

A host that offers formatting through its own menus reads the same commands as
a table: `webworkFormattingActions`, one `WebworkFormattingAction` per command
(an id `webwork.format.<name>`, a label, an icon, whether it needs selected
text), each run on a sink with `run` and offered with `offeredBy`. The link and
the two colours ask through `showWebworkLinkDialog` and
`showWebworkColorDialog`, the same dialogs the toolbar raises. The Forge module
turns each entry into a `ForgeAction`.

## Three surfaces that say what happened

**Why AI is unavailable is on the status line** (D4 §2.3, D13 §8).
`WebworkAiIndicator` sits beside the sync and undelivered-annotation
indicators and shows the reason itself ("AI: …"), not a label pointing at a
tooltip. It is absent while AI is available, while the user has switched AI
off, and in a build with no provider; selecting it retries through the
`retryAvailability` callback the desktop root binds to its transport
selector. On the phone the strip carries the icon, and the reason with *Try
again* is a row of the details sheet.

**A section an action creates does not take the view** (D4 §6.1). The
§5.5 summary insert, the iCalendar import, an extraction and a promotion all
call `showWebworkCreatedSectionNotice`: the active tab stays put, and a notice
names the new section with an *Open* action. The one exception is the
spec's — an extraction into a script opens its editor to be finished.

**Every notice goes through `tom_reusable_ui`'s `tomShowNotice`** (D4 §6.1) —
the shell's and the content packages'; no `tom_webwork_*` library calls
`showSnackBar` itself, which a test holds. A notice times out even when it offers an action (a snack
bar with one would otherwise stay until pressed, covering the status line),
after `tomNoticeDuration` of its text unless the caller states one. It has
a **kind**, and replaces an earlier notice of that kind whether on screen or
waiting, so a burst of section creations shows the latest at once; notices of
other kinds still follow one another. The AI notice offering *Install…* times
out the same way while the AI indicator keeps offering it.

**Document properties** (D4 §5.1). The Explorer's row menu offers *Document
properties…* on every build: the D13 §4.2 AI opt-out, the D32 §4.3.2 scripting
narrowing per profile (switches that can only take away), and every
preferences group this build does not know, shown read-only. Each change is
one `updatePreferences` mutation. The app-scoped settings panel carries the
other layers of the AI switch: the global one and, since D13 §4.2's folder
layer landed, one switch per open folder (`ai.folderEnabled`).

## Unsaved work on close and exit (D4 §4.5)

`close_flow.dart`. A tab is a view — a document stays open in the Explorer
while it has none — so the prompt guards the moment a document **leaves the open
set**: its last tab (`runWebworkCloseTab`) or the Explorer row's *Close
document* (`runWebworkCloseDocument`). Save / discard / cancel, listing the
changed sections (`webworkUnsavedSectionNames`, from the document's own
record). Save runs the Save button's steps (`runWebworkSaveDocument`);
discard closes the document; cancel leaves the tab and the document exactly as
they were, and so does a save that did not happen. `runWebworkSaveAll` saves
the documents dirty when it is pressed. A quit asks `runWebworkExitGuard`
through the shell's `AppLifecycleListener`: every dirty document first, then —
in a separate dialog that allows quitting — commits and annotations not yet
delivered, since both survive a restart. `webworkWorkAtRisk` is the one
question for a host with no dialogs of its own; the browser root asks it from
`beforeunload`. `webworkWorkAtRiskReason` says the same in a sentence per kind
of work, for a host that asks one question for everything it shows: inside
Tom Forge the shell is built with `WebworkShell(guardsExit: false)` and the
Webwork application answers Forge's quit through its lifecycle's `closing`.

**File tabs (D36 §6.2).** A file tab's unsaved work is its host's
(`WebworkWorkspaceHost.isDirty` / `dirtyFiles` / `save` / `settle`), and every
flow above covers it: closing the last tab on a dirty file asks the same three
questions through `showWebworkDirtyFileDialog`, worded for a file and listing
the file's own history; save-all saves the dirty files after the documents; a
quit settles them after the documents; `webworkWorkAtRisk` counts them.

## The Workspace seam (D36 §1.3, §5.3, §6)

`files/workspace_seam.dart` (the name avoids `host.dart`, which `flutter test
--platform chrome` serves as its own runner). The shell names no workspace
package (S26); a composition root that has a local file system registers a
`WebworkWorkspaceHost` on `WebworkAppState.workspaceHost`, and only then does
the activity bar and the phone drawer show *Workspace*. The host draws the
area and every file tab, says whether a remembered file still exists (a file
tab is restored only then), and owns each file's unsaved state and history.
Its `changes` are forwarded into the app state's own notifications, so the tab
row's dirty dot, the icon bar and the quit guard redraw for a file as they do
for a document. **Save, Undo and Redo act on the active tab whatever its
kind** — the icon bar's buttons, `Ctrl`/`Cmd`-`S` (bound here for documents and
files alike) and the `Z`/`Y` shortcuts ask the host for a file tab and the
document's stack otherwise. `WebworkFileEditorRegistry` maps a file kind to its
editor and `WebworkPaneViewRegistry` names the views a pane can show over a
folder; file kinds themselves (`webworkFileKindOf`) are decided here, by name,
and a todo file's family and sibling state by `tom_todo_model`'s
`TomTodoFileName`.

**The default categories are the root context.** `WebworkAppState
.categoryDefaults` — the `preferences` group's set — is what search, a board in
a tab (through `WebworkRenderScope.categoryDefaults`) and the Boards area
resolve a section's inherited categories against. Changing it re-follows every
open document's search subscription, which holds the defaults it was opened
with.

## Integrating references on save (W12, D4 §4.3)

The first step of `runWebworkSaveDocument`, before the password-strip warning
and the write, so every save reaches it — the Save button, save-all, the close
and exit prompts. It appears only when the document holds external references
(`webworkIntegrationSources`). Nothing is read before it opens: a source that
is open, or already in the hidden referenced-documents set, is listed with its
sections, and any other — not read yet, or encrypted and locked — is listed by
its locator alone. It is read only when the user ticks or expands it, through
the hidden set, the lifecycle and the P8 key flow, so a key prompt only ever
follows the user's own gesture. One that cannot be read, or whose key is
declined, is listed as unavailable with the reason; its references are kept
and the save goes on.

`WebworkIntegrateDialog` lists each source with a document checkbox, a
deep/shallow choice (shallow until changed) and one checkbox per referenced
section. **Nothing is selected by default.** A password section in a plaintext
document has no checkbox and reads "kept external: passwords cannot be
integrated into a plaintext document"; one a deep selection would reach only
through another section is listed beneath, from `webworkPreviewIntegration`.
*Keep references* saves without integrating, *Integrate + Save* integrates the
selection as one undo step and saves, and dismissing the dialog cancels the
save. A save that stops after an integration — a declined strip warning, a
declined key, a refusing backend — keeps the integrated sections and says so
(`showWebworkIntegratedNotSaved`); an integration the core refuses writes
nothing and says that (`showWebworkIntegrationRefused`).

## Save as (W14, D4 §4.4)

`runWebworkSaveAs` (`save_as_flow.dart`) converts an open document to another
format or place. It is reached from the desktop icon bar's File group and the
Explorer row menu (the row's document, not the active tab's); it is not in the
reduced phone row, whose rule the row menu satisfies. Both entries need a host,
because only a host can say where the copy goes: `WebworkShellActions
.saveDocumentAs` calls `runWebworkSaveAs` with the host's location picker.

The W14 dialog (`showWebworkSaveAsDialog`) offers every format a codec is
registered for (`webworkWritableFormats` — no KDBX on a root without its codec),
preselects one other than the source's, takes the new name (the source's,
without its extension, by default), says how many password sections a
plaintext target would strip, and for a KDBX target asks for the key: the P8
default document key when one is set, or a key for this file only (the shared
`TomKeyStep`, see *Creating a document and the key prompt*). Then the host
picks the place, W13 asks before
anything is stripped, and the conversion runs through `runWebworkStorageStep`,
so a refused write is reported like a refused save (`document.convert.failed`).

What it does to the open state:

- **the document as it is in memory is written**, unsaved changes included; the
  source container stays as last saved and is never written;
- **the tabs and the undo history move** to the converted document, which is
  the same model under the new locator (`WebworkAppState.relocateDocument`) —
  Undo after a Save as reaches what was typed before it;
- the document's own relative locators are re-relativized for the new place
  and, for a plaintext target, its password sections are removed — one history
  entry labelled *Save as*, applied only once the write has landed, so a
  refused or declined Save as leaves the document exactly as it was;
- every other open document whose references named the source now names the
  copy, as **one undo group in its own history** — an Undo in one document
  never reaches into another — and a notice says how many follow;
- a per-file key is held for the session until the write lands and persisted
  only then, and only when asked.

## The section frame, the source view and the status line (D4 §1.2–§2.4)

**The frame and its host.** `WebworkSectionEditor` names a section by a
`WebworkSectionTarget` (document locator, section id) and is given its view
mode, and it reaches the application only through the
`WebworkSectionEditorHost` above it (`WebworkSectionEditorScope`; the app
scope installs `WebworkAppState`, which implements it). The host carries the
documents and render scope, the history sink, the annotation store, the
author, focus and selection, the context menu, opening a section, the category
defaults and tree path, the frame's application-drawn parts (the AI and Run
actions, the shared overflow commands, the breadcrumb siblings, embedding) and
ports for bodies (a plain-text clipboard, the protected clipboard, notices, the
clock, the todo index, the script services); bodies reach it as their render
scope's `host`. Seam SECTION-HOST holds that no frame or body names the app
state.

**The frame bar** (`WebworkSectionEditor`, W3) carries the breadcrumb and the
view-mode toggle on its first line and, on a second line drawn only when it
has something to say, the section's **effective** categories as chips and its
annotation counts. The chips are resolved down the slot path the tab was
reached by (`webworkFrameCategories`, over core's `WebworkCategoryResolver`);
a chip the section names itself is filled, one it inherited is an italic
outline. The counts are the comments, todos and appointments the folder's
annotation store holds for the section, each shown only when non-zero, and
absent when no store is open.

A body may hand the frame **its own commands** for an overflow menu
(`WebworkFrameOverflowMenu`, keyed `webwork-frame-overflow`) through
`WebworkContentViewContext.onFrameCommands`: it registers a
`WebworkFrameCommandSource`, read when the menu opens so that what applies
follows the body's cursor, and gets back the callback that withdraws exactly
that registration. D7 §5.3 needs this because a context menu is a right-click
and a tablet has none: a spreadsheet's cell, row and column commands are
reachable from the frame as well as from the cell. The menu lists the shared
`webwork.*` actions applying at the tab's focus first (all but the Structure
group, which the icon bar carries; keyed `webwork-frame-command-<id>`), then
the body's commands whose ids are not in the table, grouped by the part of
each id before its first `.`. Every frame at least 160 px wide has it; a
narrower pane draws it only when the body registered commands, and reaches
the shared actions from the icon bar and the Explorer instead.

The chips are **editable** (W3): an own chip carries a `×`, and `+add` ends
the row — or, for a section with no chip and no count, sits on the first row
as an icon, where a pane is wide enough for it. Both go through
`webworkEditSectionCategories`, the Explorer's bulk-category edit with a
one-section selection, so each is **one** undo entry and the list keeps its
§3.1 mode: an inheriting list gains `+name`, and removing a replace list's
last name writes `-name` rather than leaving an empty list that would inherit.
`+add` refuses a name D2 §3.2 refuses, with the reason. An inherited chip has
no `×` — it is removed where it is set.

**The source view** (`WebworkSectionSourceView`, §1.3) is the frame's, not a
body's: it is the section's canonical §3.4 fragment
(`webworkSectionSourceText`), the same text for every type, so no registered
body draws a source form and `WebworkContentViewContext` carries no view mode.
The `id:` line sits read-only above the editor. An edit applies on commit —
blur, *Apply*, or Ctrl/Cmd-Enter — through `webworkApplySectionSource`, which
validates with the codec's decode and §3.4 round trip (what every store reads a
part with) and writes through the D2 §2.3 API as **one** undo group. It refuses,
with the reason shown inline and the model untouched: malformed YAML, a field
the decode rejects, an invalid category name, a changed `id`, `type`,
`created`, `modified` or `source` — the §3.1 field-11 anchor is shown and never
hand-edited, because it is how the import that made the section finds its
source again; re-anchoring is the connector's `updateSource`. While nothing is pending the text follows the model;
a pending edit is never overwritten (*Revert* discards it). A password section
has no source view anywhere. The tab's `WebworkViewMode` is `rendered`,
`source` or `split`; `webworkEffectiveViewMode` draws a password section
rendered and, on the phone, a split tab rendered — the phone's toggle offers
rendered and source only.

**The status line** (`WebworkStatusLine`, §2.3 / W4) shows, left to right, the
sync indicators (storage and merge state are one widget), the document's name
and format mode (`dir` / `zip` / `kdbx`), the key lock (closed for KDBX, open
for plaintext), the section's headline, type and short id (`…--3f9a12bc`),
the modified dot with the last-save time, and the view mode — then the
undelivered-annotation and AI indicators, and, on a root that bound a
`TomSignIn`, the sign-in item (`TomSignInIndicator`, D3 §5): **Sign
in**, which raises the token dialog for the root's host outside any command,
or the host and account the session is signed into, whose popover carries the
root's note ("kept for this tab only; a reload signs you out"), *Replace the
token…* and *Sign out*. The phone strip carries it as an icon. The desktop
roots bind none. Every field opens a detail popover;
the view-mode field's is the menu that switches the mode. The last-save time is
`WebworkOpenDocument.savedAt`, which the store stamps at the commit, so the
save flow, Save all, a sync push and Save as all set it. The line is **as
tall as its one line of text** — 24 px at least, more under a larger
text-scale setting — and every field stays single-line and ellipsizes; a
fixed height painted scaled glyphs over the editor (woneqrc7, D4 §2.3). The
same floor-not-height rule sizes the phone strip (32 px) and the tab row
(36 px).

**The icon bar's View group** (§2.4 / W5) holds split-right and the source
toggle: on, it opens the source beside the rendered view; off, it returns the
tab to rendered. Disabled on a password section, with the reason as tooltip.

## Creating a document and the key prompt (W10, W11, D4 §4.1–§4.2)

`runWebworkCreate` (`open_flow.dart`) shows the W10 dialog
(`showWebworkCreateDialog`), which collects in the §4.1 order:

- **Name**, from which the host derives the file name.
- **Format** — the formats a codec is registered for (`webworkWritableFormats`;
  no KDBX on the browser root), each stating its consequence
  (`webworkFormatConsequence`: readable files and no password sections, or
  encrypted with a key and able to hold password sections).
- **Location** — the field opens the host's location picker with the name and
  format chosen so far; the place it answers is shown, and *Create* waits for
  one. Changing the format clears it, because a place carries its format's
  extension; a place whose extension names another offered format switches
  the format to it.
- **Key** (KDBX only) — `TomKeyStep` (`tom_reusable_ui`'s credentials
  component, with the key fields and the W11 prompt `showTomKeyDialog`; Webwork
  keeps the key controller and the flow that registers what is entered): the
  P8 default document key, preselected when one is set, or a key for this file
  only — a passphrase and/or a key file — with *Remember for this file*.

A key for the file alone is registered for the session before the write and
persisted as a per-file override only once the document has landed; a create
that does not land drops it again (`webworkForgetSessionKey`). Save as (W14)
uses the same key step.

The W11 key prompt (`showTomKeyDialog`, raised by `withWebworkKeyFlow`
on open, create and save, and by `resolveWebworkKeyBlocks` for sync) names the
file and its locator, says why no configured key opened it, and takes a
passphrase and/or a key file with *Remember for this file*
(`TomKeyFields`; `offersRemember: false` leaves the checkbox out where
the answer is given, as in the Settings editors). A key file comes from the
host: a composition root whose actions implement `TomKeyFilePicker` gets a
*Key file* row — the desktop root through the platform's file dialog. A
remembered override stores the key file's locator, not its bytes, and the
settings container reads it again next session. The browser root has no KDBX
codec, never reaches a key dialog, and implements no picker.

## The password-strip warning (W13, D10 §4)

Before a write to a plaintext target would drop password sections — a save of
a plaintext document holding them in memory, or a Save as from KDBX —
`showWebworkStripWarning` lists every section by headline and short id
(`webworkStrippedSections`, by the serializer's own predicate) and says that
they and every reference to them will be absent from the plaintext copy, that
a warning entry is recorded in the manifest, that converting back does not
recover them, and — when the document comes from a KDBX container that stays
as it is — that the KDBX original keeps them. The primary action reads
*Export without passwords*; **Cancel is the default action**: it has the
focus, so Enter cancels, and Escape or a tap outside cancels too.

## A document that could not be opened, created or saved

`runWebworkOpen`, `runWebworkCreate`, `runWebworkSave` and `runWebworkSaveAs`
are the four lifecycle commands, and all four run their storage call through
`runWebworkStorageStep`. A host supplies what it alone can do — a file picker,
a locator field — and the shell does the rest, so both composition roots
report a refusal the same way.

A refusal is a **dialog** carrying the storage layer's own sentence and the
locator: the user asked for a document and there is none. **"Try again" is
offered only where it can end differently** — the backend did not answer, or
asked to wait. Nothing at the locator, a Git LFS pointer and a file that is not
a Webwork container are facts about what is stored, and the same request meets
the same fact. The failure is logged from the same notice that is shown
(`document.open.failed`, `.create.failed`, `.save.failed`,
`.convert.failed`), with the locator
and the failure's type and never its sentence.

A host passes `explain` for a failure only it can explain. A missing token
needs none: the storage step asks for one, and on the browser root the status
line's **Sign in** holds the same dialog outside a command.

## A document that was saved without some of its sections

A bundle that had to leave password sections out says so when it is opened:
`WebworkAppState` reports a notice the first time that document enters the
workspace in a session, naming the sections by headline. It is a notice and
not a dialog, because nothing can be chosen. A document reopened in the same
session says nothing further; a new session says it again.

## A document with parts that could not be read (D33 §2.5)

A container whose part is hand-broken — a tab in a block scalar's
indentation — opens without that section (`WebworkDocument.partLoadErrors`).
When it enters the workspace, `WebworkAppState` reports **one notice per
document, on every open**, naming each part, its line and the cause, logged
as `document.part.unreadable` with the locator, the section ids and the lines.
Every open rather than once per session, because the broken part is still in
the container and its section is still missing from what is shown; a notice
said once would leave the next open looking whole. A Save as moving the
document to another locator does not repeat it.

The missing slot is marked where it is drawn. The Explorer row reads *section
could not be read* with an error icon (`webwork-tree-unreadable-<id>`) rather
than the broken-reference link icon, and its tooltip carries the part, the
line and the cause; the section frame draws the same marker
(`webwork-embed-unresolved-unreadablePart`), with no retry, because the part is
mended on disk and the document reopened. Both read from
`unresolvedFrom`'s `unreadablePart` reason.

The document is saved as usual — the store leaves the broken part exactly as
it is — but a Save as into another container cannot carry the part, and the
W14 dialog says so (`webwork-save-as-unreadable`) before the place is asked
for. A statement rather than a confirmation: Cancel is the alternative. The
model keeps the errors after the move, so the slot stays marked and its
tooltip still names the source container, where the part is.

**A broken root fails the open.** With no root there is nothing to show, so
both stores refuse the load naming the container, the part and the line, and
the open reports it through the ordinary storage-failure dialog.

## A row or column operation across documents (D7 §6)

`runWebworkSheetShift` performs a D7 §6 insert or delete as **one** entry in the
history of the document the gesture was made in. Core rewrites the sheet and
the sheets of its own document; this adds what only the workspace can reach —
sheets in the other open documents that read this one, whose inverses are
captured and joined with `WebworkUndoStack.recordForeign`, and the annotation
anchors in the folder's store. A render scope carries it as
`restructureSheet`, which the grid's context menu calls. A script run that
restructured a sheet is followed the same way: `runWebworkScriptSection` opens
a history group around the run and hands the shifts the run reports to
`followWebworkSheetShifts`, so the run and what it moved elsewhere are one Undo.

## Recalculation across open sheets (D7 §2.3)

`WebworkAppState.sheetEngines` is the shell's one `WebworkSheetEngines`
registry. Opening a document follows it — an engine per spreadsheet section,
fed by the document's §8.2 stream — and closing it unfollows it, so a formula
that read it reads `#REF!` again. `renderScopeFor` hands the registry to every
body as `WebworkRenderScope.sheetEngines`; the grid takes its engine from there,
so an edit in one open sheet recalculates the cells of every open sheet that
reads it, in any open document, and the reading grids repaint.

## Navigation: the Explorer, the breadcrumb and search (D4 §6)

**The Explorer** (`WebworkExplorerPanel`, §6.1 / W2) draws every open document
as a root of its own, then the active document's TOC as a foldable sub-panel
(left out of the phone drawer, which has a TOC tab), then **LOCATIONS**. Its
view state — folds, selection, which sub-panels are open — is a
`WebworkExplorerController` on the app state, so it outlives the panel.

- **Across documents.** The tree follows a cross-document reference into the
  document it names and resolves each level from the document that holds it
  (`WebworkTreeBuilder`, with the workspace's resolver). A node is **external**
  (badge ↗, no move offered) whenever its document is not the tree's root
  document — past the crossing slot and equally through a bare `#uuid` inside
  the referenced document — and when it was reached through another
  document's slot, whose move would write that document.
- **Folding** is per tree position, not per section: a section in two places
  folds in one of them.
- **Reveal-on-activate.** When the active tab changes, its section's ancestors
  unfold, it becomes the selection, and the tree scrolls only as far as it
  takes to show it.
- **A dirty dot** marks every section in an open document's
  `WebworkDocument.unsavedSectionIds`, beside the document's own dot.
- **Drag** a row onto the top or bottom third of another to put it beside that
  row, onto the middle to put it inside. (Dropped on a pane instead, a row
  opens there — see *Panes* below. The root and an embedded row are dragged
  too, for that, and the tree's rows simply do not take them:
  `WebworkExplorerSlot.movable`.) `webworkMoveTreeSlot` writes it as one
  §2.3 `moveChild` — **one undo entry** — and refuses, with the reason shown, a
  move of the root, a move into the section's own subtree (followed across
  references), a move into another document, and a move of an *embedded* slot,
  which belongs to the block of its parent's body that places it. On a touch
  screen a drag starts sideways, so a vertical swipe still scrolls.
- **Multi-select**: ⌘/Ctrl-click adds or removes a row, ⇧-click selects the drawn
  range. A selection lives in **one document**, because each bulk operation is
  one undo group and a group belongs to one document's history. With two or
  more selected a bar offers **categories** and **delete**; the row menu offers
  both for the selection the row is in, or for the row alone. Categories
  (`runWebworkBulkCategories`) adds and removes names in each list's own §3.1
  mode — `+name` into an inheriting list, so nothing inherited is cut — as one
  group. Delete (`runWebworkBulkDelete`) lists what goes, never the root, and
  is one group.
- **LOCATIONS**: ⊕ is the host's `openDocument` — the D3 §1.2 location picker
  and `runWebworkOpen`. A host whose actions also implement
  `WebworkLocationBrowser` (both roots do) lists the registered locations as
  rows, each opening from that place. With no host the section is absent.
  A location forgotten in the picker (D3 §6) leaves the rows at once:
  `showWebworkLocationPicker` tells the app state
  (`WebworkAppState.locationsChanged`), found from the calling context because
  the sheet's route sits above the app scope.
- **The category filter** of the Categories area narrows the tree to the
  sections that carry the category, with the path down to each, and leaves out
  a document holding none; a bar at the top says which category and lifts it.

**The breadcrumb** (§6.2) ends in a small arrow when the open section has
siblings: `WebworkBreadcrumbSiblings` lists every child slot of its parent that
an open document holds (`webworkBreadcrumbSiblings`), the open one shown and not
offered, and choosing one opens it — in its own document when the slot is a
reference.

**Search** (§6.4 / W16) adds a category filter beside the type filter — the
app's one `WebworkAppState.categoryFilter`, which the Categories area sets
too. Its choices are every effective category in the index plus each one's ancestors
(`webworkSearchCategories`), and core's `WebworkSearchQuery.category` matches
descendants, so `docs` finds `docs/api`. Each hit shows a snippet: the text
around the first query term (`webworkSearchSnippet`), matched as the index
matches. A password section is indexed by its Title alone and says *(Title
match only)* instead.

## The Categories area, the side panel and panes (D4 §2.1–§2.2)

**The Categories area** (`WebworkCategoriesPanel`) is the category hierarchy of
the open documents, built from the index's **effective** sets — so a section
inside a `docs` container is in `docs` whether its own list says so or not —
with every ancestor of each path (`docs/api` lists `docs` too), ordered as a
tree (`webworkCompareCategoryPaths`). Each row counts the sections it holds,
descendants included (D2 §3.2), lists them when tapped (a listed section opens
in the active pane), and carries a **filter toggle**. The filter is
`WebworkAppState.categoryFilter`, one value for the Explorer and Search alike;
it lapses where it is read (`effectiveCategoryFilter`) once nothing open
carries it.

**The side panel** has one draggable separator against the editing area. Its
width is `WebworkWorkspaceController.sidePanelWidth`, clamped to 180–640 and
drawn at most half the window (`webworkSidePanelWidth`).

**One document's pane.** Given a `documentLocator`, `WebworkEditorPane` shows
that document only: its tab row holds that document's section tabs, its body
the one of them last in front (`WebworkWorkspaceController.latestTabFor`, which
the workspace records on every change), and the row offers no split. That is
how a host that gives each document an editor of its own — Forge — renders each
over the one session workspace; `activateTab` puts a given tab in front.

**Panes** carry the §2.2 drag-and-drop matrix in `WebworkEditorPane`:

- a tab onto a tab reorders or moves it there; onto another pane's row or body
  moves it to the end;
- an **Explorer row** onto a pane's row or body opens its section there (in the
  open document that holds it, for a reference);
- either onto a pane's **left or right edge** — a band at most 48 px, never
  more than a fifth of the pane — opens a new pane on that side
  (`moveTabToNewPane`, `openSection(newPaneAt:)`), taking half of the split
  pane's width. At four panes the edges accept nothing, so the highlight moves
  to the pane and the drop lands there.

The Explorer's own reorder and these never compete: both carry a
`WebworkExplorerSlot`, but the tree's rows take a slot only from their own
document and only where it can move, and the panes are elsewhere on screen.

**Pane separators** drag (`resizePanes`): the two panes beside one trade
width, and neither drops below 96 px or half their combined width. Panes are
laid out by their weights, so a split or a closed pane leaves the others'
proportions as they were.

**The arrangement persists in device settings.** `WebworkLayoutPersistence`
(`WebworkAppState.layoutPersistence`) writes the workspace's
`WebworkWorkspaceLayout` — open documents, panes with weights and tabs, view
modes, the active tab and pane, the side panel's width, the phone overlay
cluster's corner and arrangement — through a `write`
callback the composition root binds, because where device settings live is the
root's decision. It is **inert until armed**, so the empty workspace a start
begins with never overwrites the stored arrangement, and **debounced** (750 ms),
so a separator drag is one write; a change that leaves the layout as written
writes nothing. A refused write is not taken as written, so the next flush tries
again. The desktop root maps it to the device file's `sidePanelWidth`,
`overlayClusterCorner`, `overlayClusterArrangement` and `workspaceLayout` keys.
The AI trail panel keeps its own key, `aiTrailPanel`, written by its controller
rather than this writer; *Reset pane layout* clears it with these four.

`restoreWebworkWorkspace` re-opens the remembered documents **through the
lifecycle** and lays out their tabs, then arms the writer. **It never prompts**:
a document opens only if the keys and tokens the device already holds open it;
one that would need a key or token typed, or that cannot be opened at all, is
skipped with a notice (`workspace.restore.skipped`) and its tabs dropped. A
start that asked for keys to documents nobody has asked to see yet, in an
order nobody chose, would be worse than one click in LOCATIONS. If the user
arranged the area while the start was still reading settings, the documents
still reopen but the user's panes are kept.

## The phone shell (D4 §3, W6–W9)

`WebworkPhoneShell` is what `WebworkShell` builds below the 600-lp shortest
side: one editor filling the screen, the §3.1 reduced icon row (save, undo,
redo, formatting, overflow — no hamburger), a compact status strip and the
§3.2 overlay cluster. The strip is one line of text with a 32 px floor,
growing with the text scale; in the W7 details sheet the View row's
rendered/source control sits under the title and scrolls sideways, because
as a trailing widget it took the whole tile at double text scale (woneqrc7).

**The drawer** carries every activity area — Explorer, Search, Categories,
Boards, Collaboration, Settings — each the same widget as on the desktop, plus
a TOC tab (the phone's Explorer leaves out its TOC sub-panel). It is full
screen, so it closes from its own button; its tab row scrolls, because seven
tabs at the minimum touch size do not fit a 320-lp screen.

**The compact strip** shows the dirty dot, the section headline, the sync and
AI icons, and the details button. **The details sheet (W7)** reads the active
tab live: the document with its format mode and lock, the key state and where
the key came from, the section with its type and short id, storage, a
**Conflicts** row whose *Resolve…* closes the sheet and opens the D5 §5 merge
view over the shell, the last-save time with the modified dot, the view toggle
(rendered ⇄ source; no split on a phone, none at all for a password section),
and the AI reason when there is one.

**The overlay cluster (W8)** is `WebworkOverlayCluster`: hamburger, switch
document, create document. All of its gestures sit on one long-press
recognizer, so a tap and a hold never both fire:

- a **tap** activates the button;
- **hold, then move** carries the cluster under the finger and snaps it to the
  nearest corner on release;
- a **hold of 2 s** without moving toggles row ↔ column;
- **3 s** without a touch dims it to 40 %; a touch restores it and still
  activates what it touched.

The buttons carry semantic labels, not tooltips: a Material tooltip is itself
a long-press recognizer and would win the arena against the relocating hold.
Corner and arrangement are `WebworkWorkspaceController.overlayCorner` and
`overlayArrangement`, part of the persisted layout above.

**The document switcher (W9)** is `showWebworkDocumentSwitcher` — the shell's,
not a host's, since choosing among open documents needs nothing a host holds;
`WebworkShellActions` has no switch command. It lists every open document by
file name with its dirty dot, a lock for an encrypted one and a warning for
pending changes or conflicts, marks the active one, and brings forward the
active pane's most recent tab on the chosen document (its root section when it
has none). Its last row, *Open another document…*, runs the host's
`openDocument` and is disabled when no host is bound.

## Entry point

`package:tom_webwork_ui/tom_webwork_ui.dart` — the only one. It depends on
Flutter and `tom_webwork_core`, and on nothing else.

## Example

```dart
import 'package:flutter/material.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

void main() {
  final keys = WebworkKeyController(
    // Which key registry a build has is a composition-root decision. This
    // one holds what the key prompt collects and opens nothing, so the
    // example links no KDBX code.
    provider: TomMemoryKeyRegistry(),
    store: TomInMemoryKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    // No storage backends: this shell opens no document, and which backends
    // exist is a composition-root decision (D3 §5).
    lifecycle: WebworkLifecycleController(keys: keys, backends: const []),
    keys: keys,
  );

  // A content package registers its body editor here; without one, the
  // section renders through the built-in read-only fallback.
  state.registry.register(
    WebworkSectionType.text,
    (context, data) => Text(data.section.headline),
  );

  runApp(MaterialApp(
    home: WebworkAppScope(
      state: state,
      child: const Scaffold(body: SafeArea(child: WebworkShell())),
    ),
  ));
}
```

The compiled form of this section is
[`example/readme_example.dart`](example/readme_example.dart): every fence above
appears there verbatim, so a snippet that drifts from the API fails a test
rather than a reader.

License: GPL-3.0-or-later (all `tom_webwork_*` packages adopt the
`kdbx` / `appflowy_editor` license as the product license).

Quest context: `_ai/quests/webwork/` (D4, D5 §5, D28 §8; strategy §3.9).

Status: 0.1.0 — green under `flutter test`, with no network, credential or
device needed.

Over half of that suite is the width sweep, which pumps every shell surface at
five widths and fails on any overflow — narrow is a supported configuration
(D4 §2.4), not a degraded one. A surface that scrolls is **walked to its
end** at each size (`driveToEnd` in `test/qr8_shell_width_sweep_test.dart`):
a list builds only what is near the viewport, so a surface that is pumped and
not scrolled has been checked for its first screenful alone. Each walk names
something near the bottom of its surface that has to be there when it ends. A
new panel or a new tall dialog gets a sweep of its own, with a fixture long
enough to have a fold.
