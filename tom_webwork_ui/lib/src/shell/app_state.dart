import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:tom_query/tom_query.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../actions/action_focus.dart';
import '../actions/context_menu_seam.dart';
import '../ai/ai_controller.dart';
import '../collaboration/annotation_controller.dart';
import '../collaboration/annotation_editors.dart';
import '../content/content_view_registry.dart';
import '../content/history_commands.dart';
import '../content/render_scope.dart';
import '../content/rich_text_commands.dart';
import '../content/section_editor_hosting.dart';
import '../ai/ai_actions.dart';
import '../actions/action_table.dart';
import '../navigation/breadcrumb.dart';
import '../scripting/script_actions.dart';
import '../structure/structure_flow.dart';
import 'created_section_notice.dart';
import '../controller/workspace_controller.dart';
import '../files/workspace_seam.dart';
import '../keys/key_controller.dart';
import '../lifecycle/lifecycle_controller.dart';
import '../lifecycle/referenced_documents.dart';
import '../navigation/explorer_controller.dart';
import '../navigation/tree.dart';
import '../scripting/script_source_editor.dart';
import '../scripting/script_controller.dart';
import '../sync/sync_controller.dart';
import 'cache_controller.dart';
import 'device_settings_controller.dart';
import 'layout_persistence.dart';
import 'preferences_controller.dart';
import 'panels/settings_storage_banner.dart';
import 'shell_actions.dart';
import '../actions/sheet_shift_flow.dart';
import '../structure/section_picker.dart';
import 'panels/settings_navigator.dart';

/// The composition root the shell widgets read from: the workspace state, the
/// document lifecycle, the key flow, the content-view registry, and the derived
/// navigation services (tree builder, search index) kept in step with the set
/// of open documents.
///
/// It listens to the [WebworkWorkspaceController] and mirrors document
/// open/close into the [WebworkSearch] index so the Search panel and Explorer
/// always reflect exactly the open set.
class WebworkAppState extends ChangeNotifier
    implements WebworkSectionEditorHost {
  final WebworkWorkspaceController workspace;
  final WebworkLifecycleController lifecycle;
  final WebworkKeyController keys;
  @override
  final WebworkContentViewRegistry registry;
  final WebworkSearch search;
  final WebworkTreeBuilder treeBuilder;

  /// D3 §2.4 — documents loaded because a reference reached for them, held
  /// **hidden**: they resolve, and they add no tab, tree, sync unit or search
  /// entry. See [WebworkReferencedDocuments] for why.
  late final WebworkReferencedDocuments referenced = WebworkReferencedDocuments(
    open: lifecycle.open,
  );

  /// The one resolver every reader of a `$ref` uses: the open set first — it
  /// carries unsaved edits — and the hidden referenced documents under it.
  late final WebworkDocumentResolver resolver = WebworkLayeredDocuments(
    workspace.resolver,
    referenced,
  );

  /// The D7 §2.3 engine registry over the open documents: one engine per
  /// spreadsheet section, fed by each document's §8.2 stream, so an edit in
  /// one sheet recalculates the dependents in every open sheet that reads it.
  /// Spreadsheet bodies take their engines from it through the render scope.
  late final WebworkSheetEngines sheetEngines = WebworkSheetEngines(
    resolver: resolver,
  );

  /// The D3 §1.2 identity's author id — who what this user writes is
  /// attributed to — or [TomIdentity.unknownAuthorId] when no identity
  /// is set or no annotation controller is bound.
  @override
  String get authorId => annotations?.author ?? TomIdentity.unknownAuthorId;

  /// What "now" is and whose days the calendar surfaces read (D9 §3.2,
  /// §3.5): the calendar body opens on [CalendarClock.today], and the
  /// calendar, the appointment editor and the annotation panel's appointment
  /// rows show instants in [CalendarClock.frame]. [CalendarClock.system] — the
  /// device's clock and zone — unless a host or a test supplies another.
  @override
  final CalendarClock clock;

  /// The plain-text clipboard bodies copy to and paste from (a spreadsheet's
  /// cells); the system's unless a root gives another.
  @override
  final WebworkTextClipboard clipboard;

  /// Whether the shell prefetches the documents an opened document refers to
  /// directly (D3 §2.4). On by default; a host that must not read anything the
  /// user did not ask for turns it off.
  @visibleForTesting
  final bool prefetchReferences;

  /// The D28 §8 sync surface.
  ///
  /// Always present, and empty rather than absent for a local-only workspace —
  /// the shell asks it whether to render an indicator instead of every call
  /// site null-checking a controller.
  final WebworkSyncController sync;

  /// The D13 AI surface: the §8 gate every AI affordance reads, and the one
  /// place a model answer is asked for.
  ///
  /// Non-null for the same reason [sync] is, and unavailable by default: "no AI
  /// is wired" is a state the surface can describe truthfully — the action
  /// disables — whereas a nullable controller would push a null check into
  /// every call site on the way to the same answer.
  final WebworkAiController ai;

  /// The D13 §12.5 trail panel: the live trails of the AI sessions, and the
  /// panel's open state, height and tabs.
  ///
  /// Non-null for [ai]'s reason, and without trails by default — which is the
  /// D4 §2.2 "a root with no AI transport has no panel": the panel, its
  /// splitter and its status-line chip are all absent then.
  final TomAiTrailController aiTrail;

  /// The D32/D33 §5 scripting surface: the §1.2 gate every run affordance reads,
  /// the one place a script is asked to run, and the device-local run state the
  /// §5.4 panel shows.
  ///
  /// Non-null and unavailable by default, for the reason [ai] is. The
  /// difference from [ai] is what a false gate *means*: D32 §1.2 makes it "no
  /// host is linked", which is the S25 capability seam and cannot change while
  /// the app runs, so the affordance is hidden rather than disabled.
  @override
  final WebworkScriptController scripts;

  /// The D3 §1.2 roaming `preferences` group.
  ///
  /// Non-null for the reason [sync] is, and holding the built-in defaults
  /// until a root adopts something: "this build read no preferences" is a state
  /// the group describes truthfully, since its defaults *are* what a workspace
  /// with no settings container does.
  ///
  /// It is the one §1.2 group with no controller of its own to live on. The
  /// theme is applied by the composition root to the `MaterialApp` above this
  /// tree; the default categories are read here, as [categoryDefaults]. See
  /// [WebworkPreferencesController].
  final WebworkPreferencesController preferences;

  /// D3 §6: the one way a protected value — a password, a token, a key —
  /// reaches the clipboard. It clears the value after the `preferences`
  /// group's `clipboardClearSeconds` (30 s by default), and only while the
  /// clipboard still holds it.
  ///
  /// Over the port the root binds: the desktop roots bind one that marks the
  /// value concealed where the platform can; the default compares text over
  /// Flutter's `Clipboard`. The password field's copy (D10) consumes it; no
  /// surface copies a protected value any other way.
  @override
  late final TomProtectedClipboard protectedClipboard = TomProtectedClipboard(
    port: _clipboardPort,
    clearAfter: () => preferences.preferences.clipboardClearAfter,
  );
  final TomClipboardPort _clipboardPort;

  /// The D2 §3.3 **root context** every open document resolves against: the
  /// `preferences` group's default categories, as the set they mean.
  ///
  /// A section with no explicit categories inherits these, in the Search panel,
  /// on a board and in the Boards area alike. They are a way of *viewing* the
  /// open set, so they are applied where the shell resolves categories and
  /// nowhere else — a headless caller (an export, a D35 tool) resolves against
  /// the empty set, so its answer does not depend on whose settings it ran
  /// under.
  @override
  Set<String> get categoryDefaults =>
      preferences.preferences.canonicalCategories.toSet();

  /// The defaults the search subscriptions in [_indexFeeds] were opened with.
  ///
  /// `WebworkSearch.follow` holds its defaults for the life of the
  /// subscription, so a change to the setting is not seen by an index that is
  /// merely asked again: every open document has to be re-followed, which is
  /// what [_onPreferencesChanged] does when this and [categoryDefaults] differ.
  Set<String> _followedDefaults = const {};

  /// The D3 §3 on-disk cache's settings, or null for a build that keeps no
  /// cache on disk — in which case the settings panel has no section for it.
  final WebworkCacheController? cache;

  /// The D3 §7.1 device-local log, or null when this build keeps none.
  ///
  /// A fact the shell reports rather than a capability it uses, which is why it
  /// is here and not on [actions]: nothing in the shell writes to it, and the
  /// one surface that reads it — the Settings area's Diagnostics section — is
  /// absent when it is null.
  final WebworkDiagnosticsLog? diagnosticsLog;

  /// D34 §4.5's backend choice, or null when this build offers only the
  /// native backend — in which case the Settings area has no section for it.
  final WebworkFormulaBackendChoice? formulaBackend;

  /// Whether the D3 §1.2 settings edited in the Settings area can be kept this
  /// session — set by the composition root once it has tried to open the
  /// container. Null when the build says nothing, in which case the Settings
  /// area shows no storage banner.
  final WebworkSettingsStorageStatus? settingsStorage;

  /// The D3 §1.2 `tokens` group: what the token prompt keeps a token in, and
  /// what the Settings area's Tokens section lists, replaces and revokes.
  /// Null when the build binds no keeper — a storage command then reports the
  /// missing token instead of asking for it, and the section is absent.
  /// A root that binds [signIn] and no keeper gets the sign-in as its keeper.
  final TomTokenKeeper? tokens;

  /// The status line's sign-in item (D4 §2.3): the host a session is signed
  /// into, on a root whose credential lives for the session — the browser
  /// root. Null on a root that binds none, and the item is absent: the
  /// desktop roots keep tokens in the settings container and surface them in
  /// the Settings area's Tokens section instead.
  final TomSignIn? signIn;

  /// The D3 §1.1 device scope as the Settings area's "This device" tab shows
  /// it: where the file is, or that the build keeps none, and the device
  /// theme. Non-null for the reason [preferences] is — "this build keeps no
  /// device file" is a state it describes truthfully.
  final WebworkDeviceSettingsController device;

  /// Where the shell's own findings are recorded (D3 §7).
  ///
  /// The root's sink, for what the shell itself meets: a document that could
  /// not be opened is shown by the shell, so the shell is what has the event
  /// to log. Discards by default, so a root that binds nothing behaves the
  /// same and records nothing.
  final TomDiagnostics diagnostics;

  /// The D11 collaboration registry, or null when the composition root wired no
  /// annotation backend.
  ///
  /// Nullable where [sync] is not, and the difference is real rather than
  /// stylistic: an empty sync controller is a truthful description of a
  /// local-only workspace, whereas an annotation controller with no store
  /// factory could only ever fail every folder it was asked for. A build that
  /// has not wired collaboration says so by having none.
  final WebworkAnnotationController? annotations;

  /// The two editors the D11 §8 annotation panel borrows from the content-type
  /// packages (S26).
  ///
  /// Non-nullable where [annotations] is nullable, and the asymmetry is the
  /// same one [sync] already has: an empty registry is a truthful description
  /// of a build that wired no editors, and the panel degrades per slot. A null
  /// registry would only force every call site to null-check its way to the
  /// same answer.
  @override
  final WebworkAnnotationEditorRegistry annotationEditors;

  /// Findings the composition root wants a person to see once.
  ///
  /// The shell already drains three notice queues, and each belongs to a
  /// controller the shell itself owns. This is the fourth kind: something a
  /// **composition root** discovered, about a subsystem the shell may not name
  /// (S26). The D3 §1.4 settings bootstrap is the first — a wiped keychain
  /// leaves the settings container unopenable, and the shell has no business
  /// knowing what a settings container is.
  ///
  /// A [TomDiagnosticNotice] rather than a string, because a finding like
  /// this has to be **both shown and logged**: the root logs the event and
  /// hands over the same object carrying the sentence, so the two cannot drift.
  /// The shell consumes on display, which is what makes "once per launch" hold
  /// across rebuilds — a warning re-raised on every frame is one a user learns
  /// to dismiss unread.
  List<TomDiagnosticNotice> get notices => List.unmodifiable(_notices);
  final List<TomDiagnosticNotice> _notices = [];

  void reportNotice(TomDiagnosticNotice notice) {
    _notices.add(notice);
    notifyListeners();
  }

  /// Documents whose missing sections have been reported in this session.
  final Set<String> _strippedReported = {};

  /// Says, once, that the container [document] was read from had to leave
  /// sections out.
  ///
  /// **Once per document per session.** A document reopened ten times in a
  /// session says it once; a document opened in a new session, or on another
  /// machine, says it again. The set is never emptied on close for that
  /// reason, and it is not persisted: whether somebody has read the sentence
  /// is not a fact a device can know.
  ///
  /// **A notice, not a dialog.** The save side asks before it strips, because
  /// the user has just acted and can still choose. Here they opened a file.
  /// Nothing can be chosen, so nothing should have to be dismissed.
  ///
  /// Reported where a document enters the workspace and not by a caller of
  /// `open`, so every way in — the open dialog, a restored session, a
  /// reference that pulled a document in — says it.
  void _reportStripped(String locator, WebworkDocument document) {
    if (document.storedWarnings.isEmpty) return;
    if (!_strippedReported.add(locator)) return;
    final named = [
      for (final warning in document.storedWarnings)
        if (webworkStrippedHeadline(warning) case final headline?)
          '"$headline"',
    ];
    final count = document.storedWarnings.length;
    final which = named.isEmpty
        ? ''
        : named.length <= 3
        ? ': ${named.join(', ')}'
        : ': ${named.take(3).join(', ')} and ${named.length - 3} more';
    _notices.add(
      TomDiagnosticNotice(
        operation: 'document.opened.incomplete',
        level: TomDiagnosticLevel.info,
        fields: {'locator': locator, 'sections': count},
        message:
            '"$locator" was saved without '
            '${count == 1 ? 'a password section' : '$count password sections'}'
            '$which. A plaintext document cannot hold them, so they are not '
            'in it. The encrypted document they were saved from still is.',
      ),
    );
    // No `notifyListeners`: this runs inside the pass a workspace change
    // started, and that pass ends in one.
  }

  /// Says that parts of the container [document] was read from could not be
  /// read (D33 §2.5), naming each part, its line and the cause.
  ///
  /// **On every open**, unlike [_reportStripped]: a stripped section is gone
  /// and the sentence is a fact about the past, whereas a broken part is still
  /// in the container, its section is still missing from what is shown, and
  /// the file is still waiting to be mended. A notice that said it once would
  /// leave the next open looking whole.
  ///
  /// Shown and logged from one notice (D3 §7). The log carries the locator,
  /// the section ids and the lines — not the part names, which in a bundle
  /// are built from the headline — and never the cause's text.
  void _reportPartLoadErrors(String locator, WebworkDocument document) {
    final errors = document.partLoadErrors;
    if (errors.isEmpty) return;
    final count = errors.length;
    final notice = TomDiagnosticNotice(
      operation: 'document.part.unreadable',
      fields: {
        'locator': locator,
        'parts': [
          for (final error in errors)
            {'section': error.sectionId, 'line': error.line},
        ],
      },
      message:
          '${count == 1 ? 'A part' : '$count parts'} of "$locator" could '
          'not be read, so ${count == 1 ? 'its section is' : 'their sections '
                    'are'} not shown: '
          '${errors.map((e) => e.detail).join('; ')}. '
          '${count == 1 ? 'It is' : 'They are'} left as ${count == 1 ? 'it '
                    'is' : 'they are'} when the document is saved here; fix the '
          '${count == 1 ? 'part' : 'parts'} and reopen the document.',
    );
    diagnostics.log(notice.event);
    _notices.add(notice);
    // No `notifyListeners`: as [_reportStripped], this runs inside the pass a
    // workspace change started, and that pass ends in one.
  }

  /// Returns the pending notices and empties the queue.
  List<TomDiagnosticNotice> takeNotices() {
    if (_notices.isEmpty) return const [];
    final taken = List<TomDiagnosticNotice>.unmodifiable(_notices);
    _notices.clear();
    return taken;
  }

  /// The document-lifecycle command handlers (icon bar / overlay cluster). The
  /// standalone app sets these; when `null` the corresponding buttons disable.
  WebworkShellActions? actions;

  /// The Workspace browser (D36), when a composition root registered one;
  /// null keeps the Workspace area out of the activity bar and the drawer, and
  /// drops any remembered file tab (D36 §12).
  ///
  /// The host's [WebworkWorkspaceHost.changes] are this state's changes too:
  /// a file tab going dirty redraws the tab row, the icon bar's Save and Undo
  /// and the quit guard exactly as a document does.
  WebworkWorkspaceHost? get workspaceHost => _workspaceHost;
  WebworkWorkspaceHost? _workspaceHost;
  set workspaceHost(WebworkWorkspaceHost? host) {
    _workspaceHost?.changes.removeListener(notifyListeners);
    _workspaceHost = host;
    host?.changes.addListener(notifyListeners);
    notifyListeners();
  }

  /// D36 §5.3: the file editors, by file kind.
  final WebworkFileEditorRegistry fileEditors = WebworkFileEditorRegistry();

  /// D36 §11: the views a pane can show over a folder — the quest view first.
  final WebworkPaneViewRegistry paneViews = WebworkPaneViewRegistry();

  /// The Settings page's tab and the section its table of contents asked
  /// for (D4 §5).
  final WebworkSettingsNavigator settingsNavigator = WebworkSettingsNavigator();

  /// The host that draws this state's context menus (D12 §3.3), or null when
  /// the Explorer and the bodies draw their own — the standalone app. Forge's
  /// adapter sets it, so the tree-node, cell and card menus of a hosted
  /// document are the shell's, with the table's entries.
  WebworkContextMenuHost? contextMenuHost;

  /// D33 §3's analyzer-backed script editor, supplied by a composition root
  /// that can mount one here; null keeps every `script` section on the §3.7
  /// plain editor. A root decision rather than a shell dependency, because the
  /// editor is a Forge package whose adoption D33 §3.6 conditions on the
  /// build — its licence path, its platforms, in-memory analysis.
  @override
  WebworkScriptSourceEditor? scriptSourceEditor;

  /// The rich-text body the formatting group commands (D6 §4), when one is
  /// registered.
  @override
  final WebworkRichTextFocus richText = WebworkRichTextFocus();

  /// The Explorer's folds, selection and sub-panels (D4 §6.1), kept here so
  /// they outlive the panel, which is rebuilt whenever the area switches.
  final WebworkExplorerController explorer = WebworkExplorerController();

  /// D4 §2.1/§2.2/§3.2: writes the side panel's width, the pane arrangement
  /// and the phone overlay cluster's corner and arrangement to device settings once the composition root binds its `write` and a
  /// restore has armed it.
  late final WebworkLayoutPersistence layoutPersistence =
      WebworkLayoutPersistence(workspace);

  /// The category the Categories area filters by (D4 §2.1), or null.
  ///
  /// One value for the Explorer and the Search area alike, because the area
  /// exists to answer one question — "show me what is in `docs`" — and two
  /// filters would let the Explorer and the results disagree about it. A
  /// category with descendants filters to them too (D2 §3.2: `docs` covers
  /// `docs/api`). It lapses where it is read when no open section carries it
  /// any more, as the Search area's own dropdown always did.
  String? get categoryFilter => _categoryFilter;
  String? _categoryFilter;

  void setCategoryFilter(String? category) {
    if (_categoryFilter == category) return;
    _categoryFilter = category;
    notifyListeners();
  }

  /// The filter as it applies to the open documents now: null when nothing
  /// open carries it, so a lapsed filter never hides every row.
  String? get effectiveCategoryFilter {
    final category = _categoryFilter;
    if (category == null) return null;
    for (final entry in search.entries) {
      if (entry.categoriesEffective.any(
        (c) => tomCoversPath(category, c),
      )) {
        return category;
      }
    }
    return null;
  }

  /// Says that the host's registered locations changed — a D3 §6 forget —
  /// so the Explorer's LOCATIONS rows, which read them on every build, are
  /// drawn again at once rather than at the next unrelated change.
  void locationsChanged() => notifyListeners();

  /// The open document that holds [sectionId], preferring [locator]: what a
  /// row of [locator]'s tree opens. A row may stand for a section held by
  /// another open document, through a cross-document reference.
  String? holderOf(String locator, String sectionId) {
    if (workspace.documents[locator]?.sections.containsKey(sectionId) ??
        false) {
      return locator;
    }
    for (final entry in workspace.documents.entries) {
      if (entry.value.sections.containsKey(sectionId)) return entry.key;
    }
    return null;
  }

  /// The block a content-type editor last reported as selected (D2 §4.1), or
  /// null for a section-level anchor. See [setBlockSelection].
  WebworkBlockSelection? get blockSelection => _blockSelection;
  WebworkBlockSelection? _blockSelection;

  final Set<String> _indexed = {};

  /// The D2 §7 undo history, one per open document.
  ///
  /// Per document rather than per workspace because §7 scopes the history to a
  /// document and D4 opens several at once: a shared stack would let Ctrl-Z in
  /// one tab undo an edit in another, which is not an undo but a surprise.
  final Map<String, WebworkUndoStack> _undo = {};

  /// One subscription per open document, relaying its §8.4 conflict records
  /// into the shell's queue. Keyed on locator and rebuilt when the locator is
  /// re-opened with a new model, for the reason [_bindModel] gives.
  final Map<String, StreamSubscription<WebworkChangeEvent>> _conflictFeeds = {};

  /// The D8 §3.3 todo index per open document, converged from the same §8.2
  /// subscription the conflicts and the repaint ride.
  ///
  /// Held rather than built per frame because the Boards panel rebuilds on
  /// every change event — which, since the repaint moved onto the stream, is
  /// every keystroke — and building one re-parses every C3 body in every open
  /// document. Seam S4 forbids the coarse "document changed" event precisely
  /// so an index need not do that.
  final Map<String, WebworkTodoIndex> _todoIndexes = {};

  /// The D9 §5 event index per open document, converged from the same §8.2
  /// subscription the todo index rides.
  ///
  /// Document-scoped, which is the **workspace** half of D9 §5. A calendar
  /// *section's* editor gets its own index over that one body plus the folder's
  /// §6.1 sidecar, which is a different scope and not a filter of this one.
  final Map<String, WebworkEventIndex> _eventIndexes = {};

  /// The D2 §5 search index's subscription per open document.
  ///
  /// Separate from [_conflictFeeds] because `WebworkSearch.follow` owns its
  /// own — the initial index and the subscription are inseparable there, since
  /// a listener opened after the index would miss the events in between and
  /// one opened before it would have its work overwritten.
  final Map<String, StreamSubscription<WebworkChangeEvent>> _indexFeeds = {};

  WebworkAppState({
    required this.workspace,
    required this.lifecycle,
    required this.keys,
    this.actions,
    this.annotations,
    this.diagnosticsLog,
    this.formulaBackend,
    this.settingsStorage,
    TomTokenKeeper? tokens,
    this.signIn,
    this.diagnostics = const TomNullDiagnostics(),
    this.cache,
    this.prefetchReferences = true,
    this.clock = CalendarClock.system,
    this.clipboard = const WebworkSystemTextClipboard(),
    WebworkPreferencesController? preferences,
    WebworkDeviceSettingsController? device,
    WebworkContentViewRegistry? registry,
    WebworkAnnotationEditorRegistry? annotationEditors,
    WebworkSearch? search,
    WebworkTreeBuilder? treeBuilder,
    WebworkSyncController? sync,
    WebworkAiController? ai,
    TomAiTrailController? aiTrail,
    WebworkScriptController? scripts,
    AgentAuditLog? audit,
    TomClipboardPort clipboardPort = const TomFlutterClipboardPort(),
  }) : audit = audit ?? AgentMemoryAuditLog(),
       tokens = tokens ?? signIn,
       _clipboardPort = clipboardPort,
       registry = registry ?? WebworkContentViewRegistry(),
       annotationEditors =
           annotationEditors ?? WebworkAnnotationEditorRegistry(),
       search = search ?? WebworkSearch(),
       treeBuilder = treeBuilder ?? const WebworkTreeBuilder(),
       sync = sync ?? WebworkSyncController.unsynced(),
       ai = ai ?? WebworkAiController(),
       aiTrail = aiTrail ?? TomAiTrailController(),
       scripts = scripts ?? WebworkScriptController(),
       preferences = preferences ?? WebworkPreferencesController(),
       device = device ?? WebworkDeviceSettingsController() {
    _followedDefaults = categoryDefaults;
    workspace.addListener(_onWorkspaceChanged);
    this.preferences.addListener(_onPreferencesChanged);
    this.sync.addListener(_onSyncChanged);
    annotations?.addListener(_onSyncChanged);
    this.ai.addListener(_onSyncChanged);
    this.scripts.addListener(_onSyncChanged);
    referenced.addListener(notifyListeners);
    this.scripts.resolver = resolver;
    this.scripts.audit = this.audit;
    // D32 §2.1 / §2.2: what a script run's DOM is lent — the open-document
    // list, and the lifecycle's save.
    this.scripts.openDocuments = () => workspace.documents.keys.toList();
    this.scripts.saveDocument = _saveForScript;
    this.ai.addListener(_onAgentToolSettings);
    _onAgentToolSettings();
    // The trail view's notices join the shell's one notice queue, so a copy
    // confirmation replaces the previous one of its kind rather than stacking.
    this.aiTrail.showNotice ??=
        (context, {required kind, required message}) => tomShowNotice(
          ScaffoldMessenger.maybeOf(context),
          kind: kind,
          message: message,
        );
    richText.addListener(notifyListeners);
    _syncIndex();
  }

  /// The D35 §6 audit trail of every agent tool call made in this process.
  ///
  /// Built by the composition root over a device-local stream; the default is
  /// the in-memory log, which a root must not ship with — each root's own
  /// suite asserts it binds the persisted one.
  final AgentAuditLog audit;

  /// Keeps the trail's retention on the `agentTools` setting (D35 §10),
  /// however that setting arrived — hydrated at startup or edited in the panel.
  void _onAgentToolSettings() =>
      audit.applyRetention(ai.agentToolSettings.auditRetention);

  /// The D2 §7 undo history for [locator], or null when it is not open.
  ///
  /// The history is bound to a *model*, and a model lives as long as its
  /// handle. A merge — a lost save race or a D28 sync pull — is applied to the
  /// open document as one entry of this history (D2 §7), so the history
  /// survives it and Undo reverses it in one step. Only re-opening the locator
  /// replaces the model, and [_syncIndex] then binds a fresh history to it.
  WebworkUndoStack? undoFor(String locator) => _undo[locator];

  /// Histories on their way to a new locator, by that locator — see
  /// [relocateDocument].
  final Map<String, WebworkUndoStack> _carried = {};

  /// Moves the open document at [from] to [to] — D4 §4.4's Save as, whose
  /// converted copy "becomes the open document".
  ///
  /// [to] holds the same model, so the document **keeps its history**: the
  /// stack bound to that model moves with it rather than being replaced by an
  /// empty one, and Undo after a Save as reaches what was typed before it.
  /// Its tabs move too ([WebworkWorkspaceController.relocateDocument]). The
  /// services keyed on the locator — search, sync, the D11 store, the indexes
  /// — are released for [from] and bound for [to] by the ordinary mirror
  /// pass, which is what an open and a close already do.
  ///
  /// The source's D1 §9.3 strip notice is not repeated for the new locator:
  /// the person who converted it has just been asked about exactly that.
  void relocateDocument(String from, WebworkOpenDocument to) {
    final stack = _undo.remove(from);
    if (stack != null) _carried[to.locator] = stack;
    _strippedReported.add(to.locator);
    workspace.relocateDocument(from, to);
  }

  /// Undoes the newest entry of [locator]'s history and reports the result to
  /// the shell.
  ///
  /// The re-dirty is the §8.1 half of §7 — undoing past a save makes the
  /// document unsaved again. The document already knows (every mutation, undo
  /// included, sets `dirty`); this mirrors it into the shell's own set, which
  /// is still maintained by hand.
  Future<void> undo(String locator) => _reverse(locator, (s) => s.undo());

  /// Re-applies the newest undone entry of [locator]'s history.
  Future<void> redo(String locator) => _reverse(locator, (s) => s.redo());

  /// [locator]'s history as a tab's body reaches it from its own undo and
  /// redo keys (D6 §4, `WebworkContentViewContext.history`), or null when the
  /// locator is not open.
  ///
  /// The sink answers through [undo] and [redo] — the calls the icon bar, the
  /// shell's `CallbackShortcuts` and Forge's `forge.edit.undo` make — so a key
  /// pressed inside a body is a third way to ask for the one history, not a
  /// second history. It reads the stack through [undoFor] on every call rather
  /// than holding it, for the reason [_bindModel] gives: re-opening the locator
  /// binds a new stack, and a held one would outlive its model.
  @override
  WebworkHistoryCommandSink? historyFor(String locator) =>
      _undo.containsKey(locator) ? _DocumentHistorySink(this, locator) : null;

  /// The save a script's `document.save()` reaches (D32 §2.2): the
  /// lifecycle's, the D3 path the Save button takes — commit, advance the
  /// handle, mark the document saved, hand concurrent-save conflicts to the
  /// same place a Save's go.
  ///
  /// No dialogs: a script runs without a screen to put one on. A plaintext
  /// save still strips password sections, as every plaintext save does, and
  /// says so in the result's warnings. A storage refusal propagates, and the
  /// host reports it as the run's `saveFailure`.
  Future<WebworkSaveResult?> _saveForScript(String locator) async {
    final open = workspace.handleFor(locator);
    if (open == null) return null;
    final result = await lifecycle.save(open);
    workspace.documentSaved(locator);
    if (result.conflicts.isNotEmpty) {
      sync.recordConflicts(locator, result.conflicts);
    }
    return result;
  }

  Future<void> _reverse(
    String locator,
    Future<void> Function(WebworkUndoStack stack) act,
  ) async {
    final stack = _undo[locator];
    if (stack == null) return;
    await act(stack);
  }

  /// The rendering scope for [document] — registry, resolver and rooting
  /// document in one value (§3.7).
  ///
  /// The **one** place a `$ref` resolver is built. Both composition roots used
  /// to define an identical `resolverFor` closure of their own, which is one
  /// copy per root of a rule — "resolve against this document, then against
  /// every other open one" — that neither root is the right owner of. The
  /// shell holds the workspace, so the shell answers it.
  ///
  /// A reference resolves **relative to the document that holds it** (format
  /// spec §4.1), through the workspace's open set; a section drawn from
  /// another document re-roots the scope in that one
  /// ([WebworkRenderScope.rootedIn]).
  @override
  WebworkRenderScope renderScopeFor(WebworkDocument document) =>
      WebworkRenderScope.over(
        document,
        registry: registry,
        documents: resolver,
        references: referenced,
        onOpenSection: _openSectionInTab,
        categoryDefaults: categoryDefaults,
        restructureSheet: (section, shift) =>
            runWebworkSheetShift(this, section, shift),
        sheetEngines: sheetEngines,
        pickSheetReference: _pickSheetReference,
        host: this,
      );

  /// D7 §2.3: the section picker over the open documents, restricted to the
  /// sheets a formula in [host] may read, answering the reference relative to
  /// [host]'s document.
  Future<WebworkRef?> _pickSheetReference(
    BuildContext context,
    WebworkSection host,
  ) async {
    final document = host.document;
    final locator = document == null ? null : workspace.locatorOf(document);
    if (locator == null) return null;
    final picked = await showWebworkSectionPicker(
      context,
      app: this,
      fromLocator: locator,
      host: host,
      sheetsOnly: true,
    );
    return picked?.ref;
  }

  /// Opens [section] as a tab in the active pane (D5 §6), in whichever open
  /// document holds it.
  ///
  /// Found by identity and not by id. A collapsed embed may have been reached
  /// through a cross-document reference, so the section's document is not
  /// necessarily the one the rendering is rooted in, and an id alone does not
  /// say which: two open documents can each hold a section with one id, a
  /// copy and its original. A section no open document holds opens nothing.
  void _openSectionInTab(WebworkSection section) {
    for (final entry in workspace.documents.entries) {
      if (identical(entry.value.sections[section.id], section)) {
        workspace.openSection(locator: entry.key, sectionId: section.id);
        return;
      }
    }
  }

  /// The converged D8 §3.3 todo index for [locator], or null when it is not
  /// open. What the Boards panel aggregates over.
  @override
  WebworkTodoIndex? todoIndexFor(String locator) => _todoIndexes[locator];

  /// The converged D9 §5 workspace event index for [locator], or null when it
  /// is not open.
  WebworkEventIndex? eventIndexFor(String locator) => _eventIndexes[locator];

  /// The annotation store serving [locator]'s folder, if one is open.
  ///
  /// The one place the shell resolves a document to its store, so the content
  /// views, the panels and the status line all read the same answer.
  @override
  WebworkAnnotationStore? annotationsFor(String locator) =>
      annotations?.storeFor(locator);

  /// The section ids every **open** document in [scope]'s folder holds.
  ///
  /// What bounds retiring a GitHub Issues source (D11 §5): that store holds
  /// every annotated section of its repository, and the open documents are
  /// the only evidence of which of those are this folder's. Here and not on
  /// the annotation controller, because the controller holds stores, not
  /// documents. Hidden documents — resolved for a reference, never opened —
  /// do not count: nobody opened them as part of this folder.
  Set<String> sectionIdsOpenIn(WebworkAnnotationScope scope) => {
    for (final entry in workspace.openDocuments.entries)
      if (WebworkAnnotationScope.forDocument(entry.key) == scope)
        ...entry.value.document.sections.keys,
  };

  /// Reports the block a content-type editor has selected, or clears the
  /// selection with null.
  ///
  /// The shell keeps exactly **one** selection rather than one per open
  /// document, because there is exactly one focused editor: a selection in a
  /// background tab is not a selection the user is annotating against. Callers
  /// therefore do not have to clear a stale entry when a tab loses focus —
  /// the next report overwrites it, and [WebworkBlockSelection.appliesTo]
  /// makes a selection from elsewhere invisible to a panel it does not belong
  /// to.
  @override
  void setBlockSelection(WebworkBlockSelection? selection) {
    if (_blockSelection == selection) return;
    _blockSelection = selection;
    notifyListeners();
  }

  // ── D12 §3.3 action focus ──

  /// The Explorer row the user last pointed at, or null once the pointer has
  /// gone back into an editor. Read through `WebworkActionFocus.of`.
  WebworkTreeFocus? get treeFocus => _treeFocus;
  WebworkTreeFocus? _treeFocus;

  /// Reports the Explorer row the user tapped or opened a menu on, or clears
  /// it with null — what the editor pane does on a pointer down.
  void setTreeFocus(WebworkTreeFocus? focus) {
    if (_disposed || _treeFocus == focus) return;
    _treeFocus = focus;
    notifyListeners();
  }

  final Map<(String, String), WebworkBodyFocus> _bodyFocus = {};

  /// What the body of [sectionId] in [locator] last reported about where the
  /// user is in it, or null.
  WebworkBodyFocus? bodyFocusFor(String locator, String sectionId) =>
      _bodyFocus[(locator, sectionId)];

  /// A tab's body reports where the user is in it, or withdraws its report
  /// with null when it goes away.
  ///
  /// Kept per section rather than as one value, unlike [blockSelection]: a
  /// split shows two bodies at once, and the action focus is the *active*
  /// tab's — a report from the other pane must not stand in for it.
  @override
  void reportBodyFocus(WebworkSectionTarget target, WebworkBodyFocus? focus) {
    // A body's withdrawal is deferred past the frame it was disposed in, and
    // the state may have gone with it.
    if (_disposed) return;
    final key = (target.documentLocator, target.sectionId);
    if (focus == null) {
      if (_bodyFocus.remove(key) == null) return;
    } else {
      _bodyFocus[key] = focus;
    }
    notifyListeners();
  }

  // ── WebworkSectionEditorHost ──

  @override
  WebworkDocument? documentAt(String locator) => workspace.documentAt(locator);

  @override
  String? locatorOf(WebworkDocument document) => workspace.locatorOf(document);

  @override
  void clearTreeFocus() => setTreeFocus(null);

  @override
  WebworkBodyContextMenu? contextMenuFor(
    BuildContext context,
    WebworkSectionTarget target,
  ) {
    final drawer = contextMenuHost;
    if (drawer == null) return null;
    // The pointer is in the editor, so the Explorer row no longer stands for
    // the focus; the body's report is the focus the menu opens at.
    return (focus, at, own) {
      setTreeFocus(null);
      reportBodyFocus(target, focus);
      return drawer(WebworkContextMenuRequest(
        context: context,
        focus: WebworkActionFocus.at(this, target),
        at: at,
        own: own,
      ));
    };
  }

  @override
  void openSection(WebworkSectionTarget target) => workspace.openSection(
        locator: target.documentLocator,
        sectionId: target.sectionId,
      );

  @override
  List<WebworkTreeNode> pathTo(WebworkDocument document, String sectionId) =>
      treeBuilder.pathTo(document, sectionId, resolver: resolver);

  @override
  Widget breadcrumbSiblings(
    BuildContext context,
    WebworkSectionTarget target,
    List<WebworkTreeNode> trail,
  ) =>
      WebworkBreadcrumbSiblings(target: target, trail: trail);

  @override
  List<Widget> frameActions(
    BuildContext context,
    WebworkSectionTarget target,
  ) => [
    // The D13 §5 points: hidden where AI can never apply (§4 password
    // sections), disabled where it merely cannot right now (§8).
    WebworkAiActionButton(target: target),
    // D33 §5.1: absent unless this build links a script host and the section
    // is a `script` section.
    WebworkScriptActionButton(target: target),
  ];

  @override
  List<WebworkHostFrameCommand> sharedFrameCommands(
    BuildContext context,
    WebworkSectionTarget target,
  ) {
    final focus = WebworkActionFocus.at(this, target);
    return [
      // Everything but the Structure group, which the icon bar carries.
      for (final action in webworkActionsAt(focus))
        if (action.group != WebworkActionGroup.structure)
          WebworkHostFrameCommand(
            WebworkFrameCommand(
              id: action.id,
              label: webworkSheetActionLabel(action, focus.cell),
              group: action.group.name,
              run: () => action.invoke(context, this, focus),
            ),
            unavailable: action.unavailable(this, focus),
          ),
    ];
  }

  @override
  Future<void> embedSection(
    BuildContext context,
    WebworkSectionTarget target, {
    String? afterBlockId,
  }) async {
    final section = workspace.sectionAt(target);
    if (section == null) return;
    await runWebworkEmbedSection(
      context,
      locator: target.documentLocator,
      section: section,
      afterBlockId: afterBlockId,
    );
  }

  @override
  void runScript(WebworkSectionTarget target) {
    final section = workspace.sectionAt(target);
    if (section == null) return;
    runWebworkScriptSection(
      this,
      locator: target.documentLocator,
      section: section,
    );
  }

  @override
  void notice(BuildContext context, String message, {required String kind}) =>
      tomShowNotice(
        ScaffoldMessenger.maybeOf(context),
        kind: kind,
        message: message,
      );

  @override
  void sectionCreated(
    BuildContext context,
    WebworkSection section, {
    required String message,
  }) =>
      showWebworkCreatedSectionNotice(
        context,
        this,
        section: section,
        message: message,
      );

  void _onWorkspaceChanged() {
    _syncIndex();
    notifyListeners();
  }

  /// Runs the same mirror pass a workspace change runs.
  ///
  /// A sync cycle changes what is open in only one way — a sync unit tracked
  /// or released — and a merge it performs reaches every model-bound service
  /// on the document's own change stream (D2 §7, §8.2), so the pass has
  /// nothing to rebind for it. The pass is idempotent, so running it for the
  /// sync, annotation, AI and script controllers alike costs nothing and keeps
  /// one place that decides what is bound.
  void _onSyncChanged() {
    _syncIndex();
    notifyListeners();
  }

  /// Mirrors the open set into the derived services: the search index, the sync
  /// loop and the D11 collaboration registry.
  ///
  /// All three are driven from the same place because all three answer the same
  /// question — *which documents are open right now* — and letting them drift
  /// is how a closed document keeps costing sync requests, or how a folder's
  /// store outlives the last document that needed it.
  void _syncIndex() {
    final open = workspace.documents;
    final opened = <String>[];
    for (final entry in open.entries) {
      if (_indexed.add(entry.key)) {
        final handle = workspace.handleFor(entry.key);
        if (handle != null) sync.track(handle);
        unawaited(annotations?.retain(entry.key) ?? Future.value());
        opened.add(entry.key);
      }
      _bindModel(entry.key, entry.value);
    }
    if (opened.isNotEmpty) _afterOpen(opened);
    // Departed set first, teardown second, rather than a `removeWhere` that
    // tears down as it goes. Releasing a document notifies — `untrack` drops
    // its status and says so — and a listener that runs this pass again would
    // then be mutating `_indexed` while the `removeWhere` was still walking it.
    // Taking the names before touching anything makes the pass re-entrant
    // instead of merely usually-safe.
    final departed = [
      for (final locator in _indexed)
        if (!open.containsKey(locator)) locator,
    ];
    _indexed.removeAll(departed);
    for (final locator in departed) {
      search.removeDocument(locator);
      _todoIndexes.remove(locator);
      _eventIndexes.remove(locator);
      unawaited(_indexFeeds.remove(locator)?.cancel());
      sheetEngines.unfollow(locator);
      unawaited(sync.untrack(locator));
      unawaited(annotations?.release(locator) ?? Future.value());
      _undo.remove(locator)?.dispose();
      unawaited(_conflictFeeds.remove(locator)?.cancel());
      // D33 §5.4: a run's verdict is device state and is "discarded when the
      // tab closes". Kept here with the rest of the per-document teardown
      // rather than on the tab, because a section may be open in two panes and
      // one of them closing does not end the run.
      scripts.forgetDocument(locator);
    }

    // Last, because the pass above is what decides which indexes exist. It
    // runs on every mirror pass rather than only on an annotation event: the
    // pass already fires for the D11 controller's own notifications, and
    // re-reading buckets already in memory costs nothing, so there is no
    // second "remember to call this" site to get wrong.
    _refreshIndexAnnotations();
  }

  /// D3 §2.4 after an open: an explicitly opened document replaces any hidden
  /// copy of it, and the documents each one refers to directly are prefetched
  /// in the background.
  ///
  /// In a microtask, not inline: this runs inside the pass a workspace change
  /// started, and the prefetch's own notification belongs after it.
  void _afterOpen(List<String> opened) {
    referenced.releaseOpened(opened);
    if (!prefetchReferences) return;
    scheduleMicrotask(() {
      if (_disposed) return;
      for (final locator in opened) {
        final document = workspace.documents[locator];
        if (document == null) continue;
        unawaited(
          referenced.prefetch(
            locator,
            document,
            isOpen: (other) => workspace.handleFor(other) != null,
          ),
        );
      }
    });
  }

  /// Binds the services that are keyed on *model identity* — the undo history,
  /// the search index and the shell's reactions — to [locator]'s current
  /// [document].
  ///
  /// A merge never replaces the model: it is applied to the open document as
  /// one group whose events every subscription here already hears, and the
  /// history keeps everything before it (D2 §7). The identity check remains
  /// for the one case that does replace it — the workspace re-opening a
  /// locator that is already open, which hands over a new handle.
  void _bindModel(String locator, WebworkDocument document) {
    _reportStripped(locator, document);
    final existing = _undo[locator];
    if (existing != null && identical(existing.document, document)) return;
    existing?.dispose();
    final carried = _carried.remove(locator);
    if (carried != null && !identical(carried.document, document)) {
      carried.dispose();
    }
    final relocated = carried != null && identical(carried.document, document);
    // A model newly bound — an open, or a document opened over itself — and
    // not one a Save as moved here: the W14 dialog already said the part was
    // not carried.
    if (!relocated) _reportPartLoadErrors(locator, document);
    _undo[locator] = relocated
        ? carried
        : WebworkUndoStack(
            document,
            // An undo that could not be delivered is reported, never thrown:
            // the manager drops an entry whose undo throws, so letting a
            // failed *send* escape would cost the *act* its place in the
            // history. Routed to the same surface the panel's own write
            // failures use — the folder the document is in *now*, which a
            // Save as may have changed since the stack was made.
            onFailure: (notice) {
              final store = annotations?.storeFor(
                workspace.locatorOf(document) ?? locator,
              );
              if (store == null) return;
              annotations!.reportDeliveryFailure(store.scope, notice);
            },
          );
    // `follow`, not `addDocument`: the D2 §5 index is a **function of the
    // §8.2 stream**, so an edit converges it without any surface remembering
    // to ask. `follow` owns the initial index as well as the subscription,
    // because the two are inseparable — a listener opened after the index
    // would miss every event in between, and one opened before it would have
    // its work overwritten by the index that followed.
    _follow(locator, document);
    sheetEngines.follow(locator, document);
    _todoIndexes[locator] = _buildTodoIndex(locator, document);
    _eventIndexes[locator] = _buildEventIndex(locator, document);
    _bindShellReactions(locator, document);
  }

  /// (Re-)opens [locator]'s search subscription against [_followedDefaults].
  void _follow(String locator, WebworkDocument document) {
    unawaited(_indexFeeds.remove(locator)?.cancel());
    _indexFeeds[locator] = search.follow(
      locator,
      document,
      documentDefaults: _followedDefaults,
    );
  }

  /// A `preferences` change: re-resolve every open document when the default
  /// categories moved, and repaint either way.
  ///
  /// Only the search index holds its defaults; a board and the Boards area
  /// project in `build`, reading [categoryDefaults] each time, so the repaint
  /// is all they need. The index is the one a straightforward implementation
  /// leaves behind, because asking it again returns the old resolution.
  void _onPreferencesChanged() {
    final next = categoryDefaults;
    if (!_sameSet(next, _followedDefaults)) {
      _followedDefaults = next;
      for (final locator in _indexFeeds.keys.toList()) {
        final document = workspace.documents[locator];
        if (document != null) _follow(locator, document);
      }
    }
    notifyListeners();
  }

  static bool _sameSet(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  /// Builds the D9 §5 workspace event index for [locator].
  WebworkEventIndex _buildEventIndex(
    String locator,
    WebworkDocument document,
  ) => WebworkEventIndex.build(
    sections: document.sections.values.toList(),
    annotations: annotationsFor(locator),
  );

  /// Builds the D8 §3.3 index for [locator] against the folder's store.
  WebworkTodoIndex _buildTodoIndex(String locator, WebworkDocument document) =>
      WebworkTodoIndex.build(
        sections: document.sections.values.toList(),
        annotations: annotationsFor(locator),
        author: annotations?.author,
      );

  /// Brings every held todo index's **anchored** half up to date.
  ///
  /// Two different situations, and the second is why this is not simply a
  /// refresh. A folder's store arrives *after* its documents open — the D11
  /// §4.2 form choice is a storage read, and the GitHub backend loads over the
  /// network — so an index built at open time may have been built against no
  /// store at all, or against one a §5 migration has since replaced. A refresh
  /// cannot fix that, because the store is what it reads *from*; only a
  /// rebuild can.
  void _refreshIndexAnnotations() {
    for (final locator in _todoIndexes.keys.toList()) {
      final store = annotationsFor(locator);
      final todos = _todoIndexes[locator]!;
      final events = _eventIndexes[locator];
      final matches =
          identical(todos.annotationStore, store) &&
          (events == null || identical(events.annotationStore, store));
      if (matches) {
        todos.refreshAnnotations();
        events?.refreshAnnotations();
        continue;
      }
      final document = workspace.documents[locator];
      if (document == null) continue;
      _todoIndexes[locator] = _buildTodoIndex(locator, document);
      _eventIndexes[locator] = _buildEventIndex(locator, document);
    }
  }

  /// Puts [document]'s §8.4 conflict records into the shell's conflict queue,
  /// and keeps them there as the document gains and loses them.
  ///
  /// D1 §8.4 makes an unresolved conflict survive a save: the record names the
  /// section and where the losing version was retained, and both stores
  /// rehydrate it on load. Until this existed the records were durable and
  /// *invisible* — a user who hit a conflict, closed the document and reopened
  /// it saw the auto-chosen winner with nothing to say the merge was never
  /// reviewed, which from their seat is the bug §8.4 set out to close.
  ///
  /// The relay goes through `recordConflicts`, the one documented way into the
  /// queue, rather than a second entry beside it — and it is **additive** for
  /// everything the view can retire. A rich merge conflict leaves the queue
  /// through the D5 §5 view alone, the one exit D28 §8 allows; mirroring that
  /// set here would give the queue a second way to empty and put the two out of
  /// step the first time they disagreed.
  ///
  /// A §8.4 **record** is the one thing that can leave the document without
  /// the view: undoing a resolution re-records it and **redo** retires it again
  /// (D2 §7, wonecodeprpd3), and a D32 script or D35 agent can resolve one
  /// through the DOM. So a record the document no longer holds is retired here,
  /// by identity and only for its own section. That is not a second exit that
  /// can disagree with the first — the document's record set is the authority
  /// the relay admits from, so the queue must never hold a record it lacks.
  ///
  /// The subscription is per model rather than per locator because the model is
  /// what emits. A §8.3 merge records and resolves conflicts on the open
  /// document itself, so it reaches the queue through this subscription; only
  /// a re-open, which replaces the model, needs a new one.
  void _bindShellReactions(String locator, WebworkDocument document) {
    unawaited(_conflictFeeds.remove(locator)?.cancel());
    _conflictFeeds[locator] = document.changes.listen((event) {
      if (event.kind == WebworkChangeKind.conflictsChanged) {
        _relayConflicts(locator, document);
      }
      // The todo index rides this subscription rather than opening its own:
      // one stream, one listener, and no way for the two to disagree about
      // which events a document produced.
      _todoIndexes[locator]?.applyEvent(event, document);
      _eventIndexes[locator]?.applyEvent(event, document);
      // Every event, not only the conflict ones. The shell repaints because a
      // document changed, and §8.2 is the only channel that says so — the
      // alternative was six call sites remembering to ask, which is the same
      // second route the index just stopped needing and fails the same silent
      // way when a seventh surface forgets.
      notifyListeners();
    });
    _relayConflicts(locator, document);
  }

  void _relayConflicts(String locator, WebworkDocument document) {
    _retireDroppedRecords(locator, document);
    if (!document.hasConflicts) return;
    sync.recordConflicts(locator, document.conflicts);
  }

  /// Retires every flagged §8.4 record whose section the document no longer
  /// lists as unsettled. Records only: a rich conflict is the view's to retire.
  void _retireDroppedRecords(String locator, WebworkDocument document) {
    final flagged = sync.statusFor(locator)?.conflicts;
    if (flagged == null) return;
    for (final record
        in flagged.whereType<TomConflictRecord<WebworkSection>>().toList()) {
      if (document.conflictFor(record.key) == null) {
        sync.resolvedRecord(locator, record);
      }
    }
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _workspaceHost?.changes.removeListener(notifyListeners);
    layoutPersistence.dispose();
    settingsNavigator.dispose();
    // A protected value must not outlive the window that copied it.
    unawaited(protectedClipboard.clearNow());
    referenced.removeListener(notifyListeners);
    referenced.dispose();
    workspace.removeListener(_onWorkspaceChanged);
    preferences.removeListener(_onPreferencesChanged);
    sync.removeListener(_onSyncChanged);
    annotations?.removeListener(_onSyncChanged);
    ai.removeListener(_onSyncChanged);
    ai.removeListener(_onAgentToolSettings);
    scripts.removeListener(_onSyncChanged);
    aiTrail.dispose();
    richText.removeListener(notifyListeners);
    richText.dispose();
    explorer.dispose();
    // The controller's own state only; the **host** belongs to whoever built
    // it (D32 §1.2, and the resident worker isolate it holds).
    scripts.dispose();
    for (final stack in _undo.values) {
      stack.dispose();
    }
    _undo.clear();
    for (final stack in _carried.values) {
      stack.dispose();
    }
    _carried.clear();
    for (final feed in _conflictFeeds.values) {
      unawaited(feed.cancel());
    }
    _conflictFeeds.clear();
    for (final feed in _indexFeeds.values) {
      unawaited(feed.cancel());
    }
    _indexFeeds.clear();
    sheetEngines.dispose();
    _todoIndexes.clear();
    _eventIndexes.clear();
    super.dispose();
  }

  /// The nearest [WebworkAppState], or null when there is none.
  ///
  /// For a surface that is useful *without* the shell and gains something with
  /// it — the §3.7 script editor renders and edits standalone, and offers its
  /// §5.1 keyboard shortcut only where there is a controller to run against.
  /// A body that asserted would be a body the D5 §5 merge view and a content
  /// package's own widget test could not draw at all.
  static WebworkAppState? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_WebworkAppScope>()?.state;

  /// Looks up the nearest [WebworkAppState] from the widget tree.
  static WebworkAppState of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<_WebworkAppScope>();
    assert(scope != null, 'No WebworkAppScope found in the widget tree.');
    return scope!.state;
  }
}

/// Provides a [WebworkAppState] to the subtree and rebuilds dependents when it
/// (or the workspace it forwards) notifies.
class WebworkAppScope extends StatelessWidget {
  final WebworkAppState state;
  final Widget child;

  const WebworkAppScope({super.key, required this.state, required this.child});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) => _WebworkAppScope(
      state: state,
      // The frames and bodies below reach the application only through this.
      child: WebworkSectionEditorScope(host: state, child: child),
    ),
  );
}

class _WebworkAppScope extends InheritedWidget {
  final WebworkAppState state;

  const _WebworkAppScope({required this.state, required super.child});

  // The [ListenableBuilder] above only rebuilds this widget when [state]
  // actually notified, so a rebuild always means the state changed — even
  // though the (mutable, in-place) [WebworkAppState] instance is identical.
  // Always re-notify dependents.
  @override
  bool updateShouldNotify(_WebworkAppScope oldWidget) => true;
}

/// [WebworkAppState.historyFor]'s answer: one document's D2 §7 stack behind
/// the seam a body's undo and redo keys use.
class _DocumentHistorySink implements WebworkHistoryCommandSink {
  const _DocumentHistorySink(this._app, this._locator);

  final WebworkAppState _app;
  final String _locator;

  @override
  bool get canUndo => _app.undoFor(_locator)?.canUndo ?? false;

  @override
  bool get canRedo => _app.undoFor(_locator)?.canRedo ?? false;

  @override
  Future<void> undo() => _app.undo(_locator);

  @override
  Future<void> redo() => _app.redo(_locator);
}
