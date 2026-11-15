/// qr8 — the D4 shell chrome, laid out across the width range it claims to
/// support.
///
/// Three overflow-class bugs shipped in already-written chrome and were found
/// by accident, while writing woneprp12's tests for a *different* surface. They
/// survived because every widget test in this package had pumped the shell at
/// exactly one size, and because `dart analyze` cannot see a layout.
///
/// The failure has a shape worth naming: **the widest single field is never the
/// problem — the combination is.** A bar that ellipsizes its locator correctly,
/// ellipsizes its headline correctly, and ellipsizes its sync label correctly
/// can still overflow when all three are wide at once, because each test only
/// ever made one of them wide. The same applies down the vertical axis: a
/// column whose header is fixed and whose body is `Expanded` is correct at
/// every height a test ever gave it and broken at the height a phone in
/// landscape actually has.
///
/// So this file does one thing: it pumps every D4 surface at each of a handful
/// of representative window sizes, feeds it the widest and tallest content the
/// presentation layer can legitimately produce, and fails if Flutter reports an
/// overflow. `tester.takeException()` is the whole assertion.
///
/// **No goldens, deliberately.** A golden would catch these too, and would also
/// turn every legitimate padding or type-scale change into a batch of images to
/// re-approve — which is how a suite stops being run. What is being asserted
/// here is not "this looks like it did yesterday" but "this fits", and that is
/// exactly one bit per pump.
///
/// The dialogs are opened through their real `show*` helpers, driven by a tap,
/// never by pumping the view directly. woneprp12's group-F tests pumped
/// `WebworkMergeView` and passed while `showWebworkMergeView` was broken — the
/// route mounts under the *root* navigator's overlay, above the
/// `WebworkAppScope` the shell installs inside `MaterialApp.home`, so the
/// lookup from inside the route asserted. **A dialog's route is part of its
/// contract**, and a test that skips the route cannot see the route break.
///
/// **woneqrc7 added two axes and a check.** Every sweep below runs once more
/// at the narrowest size under `MediaQuery(textScaler: TextScaler.linear(2.0))`
/// — installed through `MaterialApp.builder`, so a dialog's route sees it as
/// the shell does — because a bar sized for one line of 11 px text does not
/// hold one line of 22 px text, and nothing else in the suite had ever asked.
/// Group F pumps every remaining `showWebwork*` helper; and WONEQRC7-4 reads
/// `lib/src/` and fails naming any public `Future<…> showWebwork*` this file
/// does not pump, so a dialog added to the package is swept or is a red test.
library;

import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_ai_trail_ui/tom_ai_trail_ui.dart';
import 'package:tom_credentials_ui/tom_credentials_ui.dart';
import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_llm/tom_llm.dart';

// ── The sizes ──────────────────────────────────────────────────────────────

/// The window sizes every surface is pumped at.
///
/// Five rather than four: the listed set (phone portrait/landscape, tablet,
/// wide desktop) skips over 600–720 logical pixels entirely, and that band is
/// where two shipped decisions collide — it is wide enough for the *desktop*
/// shell (shortest side ≥ 600) but narrow enough for the merge view's *narrow*
/// branch (< 720). One of the three woneprp12 bugs was found at ~660. A range
/// no size in the sweep lands in is a range the sweep does not cover.
const _sizes = <String, Size>{
  'phone portrait': Size(360, 800),
  'phone landscape': Size(800, 360),
  'narrow desktop': Size(660, 720),
  'tablet portrait': Size(768, 1024),
  'wide desktop': Size(1920, 1080),
};

/// One pump: a window size and a text scale.
typedef SweepAxis = ({String name, Size size, TextScaler scaler});

/// The five sizes at the default scale, then the narrowest at 2.0 (woneqrc7).
///
/// Double is the largest scale the platform settings offer on every target,
/// and the narrowest size is where a fixed height first fails; a second
/// scaled size would find what this one finds, later.
final List<SweepAxis> _axes = [
  for (final entry in _sizes.entries)
    (name: entry.key, size: entry.value, scaler: TextScaler.noScaling),
  (
    name: 'phone portrait ×2 text',
    size: const Size(360, 800),
    scaler: const TextScaler.linear(2.0),
  ),
];

/// The scale the current pump runs at, read by [host] and [launcher].
///
/// A file-level value rather than a parameter: the twenty-five sweeps below
/// take `(tester, size)` and build their widget through one of two hosts, and
/// the axis is a property of the pump, not of the surface. [sweep] sets it
/// before the body runs and resets it after.
TextScaler _textScaler = TextScaler.noScaling;

/// Installs [_textScaler] where every route reads it — the shell's and a
/// dialog's alike. `MaterialApp.builder` wraps the navigator, so a `MediaQuery`
/// around the home widget alone would scale the shell and leave a dialog at 1.0.
Widget scaled(BuildContext context, Widget? child) => MediaQuery(
  data: MediaQuery.of(context).copyWith(textScaler: _textScaler),
  child: child!,
);

// ── The widest plausible content ───────────────────────────────────────────

/// A locator as long as a real GitHub-backed workspace produces.
const longLocator =
    'github:al-the-bear/second-brain/library/2026/q3/'
    'engineering/handbooks/distributed-systems-second-edition.webwork.kdbx';

const otherLocator =
    'github:al-the-bear/second-brain/library/2026/q3/'
    'operations/runbooks/incident-response-and-escalation.webwork.kdbx';

const longHeadline =
    'Chapter 12 — Conflict-aware merge across partitioned '
    'replicas, with worked examples';

const idRoot = '00000000-0000-4000-8000-000000000001';
const idPart = '00000000-0000-4000-8000-000000000002';
const idChapter = '00000000-0000-4000-8000-000000000003';
const idLeaf = '00000000-0000-4000-8000-000000000004';

/// The longest label `TomSyncPresentation` can emit.
///
/// `'Offline — $pending'` is the only branch that concatenates two variable
/// parts, and the count is unbounded, so it beats `'N files need a key'`,
/// `'Paused until HH:MM'` and every fixed string. Three digits is not a
/// contrivance: the D3 §4 journal length is however many commits a long
/// offline stretch produced.
final loudStatus = TomSyncStatus(
  locator: longLocator,
  state: TomSyncState.dirty,
  pendingCount: 128,
  conflicts: const [],
  offline: true,
  lastSyncedAt: DateTime.utc(2026, 8, 2, 9, 30),
  lastError: null,
);

final loudAggregate = WebworkAggregateSyncStatus(
  documentCount: 2,
  state: TomSyncState.dirty,
  dirtyDocuments: 2,
  conflictCount: 0,
  pendingCount: 128,
  offline: true,
  keyRequiredDocuments: 0,
  rateLimitKind: null,
  rateLimitedUntil: null,
  lastSyncedAt: DateTime.utc(2026, 8, 2, 9, 30),
);

// ── Fixtures ───────────────────────────────────────────────────────────────

/// A document deep enough that the section frame's breadcrumb has four rungs,
/// each with a headline long enough to matter.
WebworkDocument deepDocument() {
  final d = WebworkDocument.of(
    rootId: idRoot,
    sections: [
      WebworkSection(
        id: idRoot,
        headline: 'The Distributed Systems Handbook, Second Edition',
        type: WebworkSectionType.container,
        children: [WebworkChild(ref: const WebworkRef(sectionId: idPart))],
      ),
      WebworkSection(
        id: idPart,
        headline: 'Part III — Replication, Consistency and Recovery',
        type: WebworkSectionType.container,
        children: [WebworkChild(ref: const WebworkRef(sectionId: idChapter))],
      ),
      WebworkSection(
        id: idChapter,
        headline: longHeadline,
        type: WebworkSectionType.container,
        children: [WebworkChild(ref: const WebworkRef(sectionId: idLeaf))],
      ),
      WebworkSection(
        id: idLeaf,
        headline:
            'Worked example — a three-way merge over a partitioned replica',
        type: WebworkSectionType.text,
        content: {'text': 'The body of the section.'},
      ),
    ],
  );
  return d;
}

WebworkOpenDocument opened(String locator, [WebworkDocument? document]) =>
    WebworkOpenDocument(locator: locator, document: document ?? deepDocument());

WebworkSection text(String id, String headline, String body) => WebworkSection(
  id: id,
  headline: headline,
  type: WebworkSectionType.text,
  content: {'text': body},
);

TomMergeConflict<WebworkSection> conflict({String sectionId = idChapter}) =>
    TomMergeConflict<WebworkSection>(
      key: sectionId,
      base: text(sectionId, longHeadline, 'base'),
      ours: text(sectionId, longHeadline, 'ours'),
      theirs: text(sectionId, longHeadline, 'theirs'),
      chosen: text(sectionId, longHeadline, 'theirs'),
    );

/// A controller pinned to the loudest state the presentation layer can reach.
///
/// Only [statusFor] and [aggregate] are overridden — everything the widgets
/// read goes through those two, and standing up a real engine to *arrive* at
/// this state would make the test about the loop rather than about the layout.
/// A scheduler is still supplied, because `isSyncing` is what decides whether
/// the indicator renders at all.
class _LoudSyncController extends WebworkSyncController {
  _LoudSyncController()
    : super(scheduler: TomSyncScheduler(), journal: TomMemoryCommitJournal());

  @override
  TomSyncStatus? statusFor(String locator) => TomSyncStatus(
    locator: locator,
    state: loudStatus.state,
    pendingCount: loudStatus.pendingCount,
    conflicts: const [],
    offline: loudStatus.offline,
    lastSyncedAt: loudStatus.lastSyncedAt,
    lastError: null,
  );

  @override
  WebworkAggregateSyncStatus get aggregate => loudAggregate;
}

/// The lifecycle commands, present so the icon bar and overlay cluster render
/// enabled rather than in their (narrower) disabled state.
class _NoopActions implements WebworkShellActions {
  @override
  Future<void> newDocument(BuildContext context) async {}

  @override
  Future<void> openDocument(BuildContext context) async {}

  @override
  Future<void> saveDocumentAs(BuildContext context, {String? locator}) async {}

  @override
  Future<void> importICalendar(BuildContext context) async {}

  @override
  Future<void> exportICalendar(BuildContext context) async {}

  @override
  Future<void> printSection(BuildContext context, {String? sectionId}) async {}

  @override
  Future<void> copyWithFormatting(
    BuildContext context, {
    String? sectionId,
  }) async {}
}

/// A diagnostics log that stopped, at a path as long as a real one: the
/// state in which the settings panel's last group is at its tallest.
class _StoppedLog implements WebworkDiagnosticsLog {
  @override
  String get path =>
      '/Users/a-reviewer-with-a-long-account-name/Library/'
      'Application Support/net.kyaw.webwork/logs/webwork.log';

  @override
  String? get failure =>
      'FileSystemException: No space left on device, path = the log above';

  @override
  Future<void> reveal() async {}

  @override
  TomDiagnosticLevel get level => TomDiagnosticLevel.info;

  @override
  Future<bool> setLevel(TomDiagnosticLevel level) async => false;
}

/// The location browser D4 §5's Locations sections list: two long places.
class _LocatingActions extends _NoopActions implements WebworkLocationBrowser {
  @override
  List<TomStorageLocation> get registeredLocations => const [
    TomStorageLocation(displayName: longHeadline, locator: longLocator),
    TomStorageLocation(displayName: '', locator: otherLocator),
  ];

  @override
  Future<void> openFrom(BuildContext context, String locator) async {}

  @override
  Future<bool> forgetLocation(BuildContext context, String locator) async =>
      false;

  @override
  Future<bool> registerLocation(TomStorageLocation location) async => false;
}

/// A token keeper holding a token for a long host and account.
class _LongTokens implements TomTokenKeeper {
  @override
  bool get keepsBeyondSession => true;

  @override
  Future<List<TomTokenListing>> listTokens() async => const [
    TomTokenListing(
      host: 'git.a-very-long-enterprise-hostname.example.com',
      account: 'a-reviewer-with-a-long-account-name',
    ),
  ];

  @override
  Future<bool> storeToken(TomToken token) async => false;

  @override
  Future<bool> revokeToken(String host) async => false;
}

WebworkAppState buildState({
  bool loud = true,
  WebworkAnnotationController? annotations,
  WebworkDiagnosticsLog? diagnosticsLog,
  bool settingsFull = false,
  WebworkAiController? ai,
  TomAiTrailController? aiTrail,
}) {
  final provider = TomKdbxKeyProvider();
  final keyStore = TomInMemoryKeyStore();
  final keys = WebworkKeyController(provider: provider, store: keyStore);
  if (settingsFull) {
    // The Keys section at its tallest: both defaults and a long override.
    unawaited(keyStore.saveDefaultKey(const TomKeyMaterial(passphrase: 'a')));
    unawaited(
      keyStore.saveCollaborationDefaultKey(
        const TomKeyMaterial(passphrase: 'b'),
      ),
    );
    unawaited(
      keyStore.saveOverride(
        '$longLocator.webwork.kdbx',
        const TomKeyMaterial(passphrase: 'c'),
      ),
    );
  }
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
      codecs: [
        const WebworkBundleDocumentCodec(),
        if (settingsFull) WebworkKdbxDocumentCodec(keys: provider),
      ],
    ),
    keys: keys,
    actions: settingsFull ? _LocatingActions() : _NoopActions(),
    annotations: annotations,
    diagnosticsLog: diagnosticsLog,
    tokens: settingsFull ? _LongTokens() : null,
    cache: settingsFull
        ? WebworkCacheController(
            location:
                '/Users/a-reviewer-with-a-long-account-name/Library/'
                'Application Support/net.kyaw.webwork/cache',
            persist: (_) async => false,
          )
        : null,
    device: settingsFull
        ? (WebworkDeviceSettingsController(
            location:
                '/Users/a-reviewer-with-a-long-account-name/Library/'
                'Application Support/net.kyaw.webwork/device.webwork.yaml',
            persistThemeOverride: (_) async => false,
          )..adoptThemeOverride(WebworkThemeMode.dark))
        : null,
    sync: loud
        ? _LoudSyncController()
        : WebworkSyncController(
            scheduler: TomSyncScheduler(),
            journal: TomMemoryCommitJournal(),
          ),
    ai: ai,
    aiTrail: aiTrail,
  );
}

/// An annotation controller whose `collaboration` group is already pinned for
/// two long locations, and whose last write was refused.
///
/// The settings panel's collaboration section renders nothing without a
/// controller, so a sweep that omitted one would pump the panel and skip the
/// widest row on it. Two locations rather than one, because this section's
/// width comes from a *repeated* row and a column that fits once can still
/// overflow vertically at 360×800; and refused, because the warning tile is
/// only ever laid out in that state.
WebworkAnnotationController pinnedAnnotations() {
  final controller = WebworkAnnotationController(
    settings: WebworkCollaborationSettings(
      forms: {
        longLocator: WebworkCollaborationForm.kdbx,
        otherLocator: WebworkCollaborationForm.yaml,
      },
    ),
    createStore: (scope, backend, form) => throw UnimplementedError(),
    persistSettings: (_) async => false,
  );
  // Drives `settingsPersisted == false`, which is the only state the
  // "applied, but not saved" tile exists in.
  unawaited(controller.applySettings(controller.settings));
  return controller;
}

/// Hosts [child] exactly the way `tom_webwork_app` hosts the shell.
///
/// `Scaffold(body: SafeArea(…))` is not decoration: the shell's chrome is full
/// of `InkWell`s and `Tooltip`s, and those assert without a `Material`
/// ancestor. A harness that omits it is not testing the app's composition, and
/// the resulting error widgets are unbounded — which then reads as a layout
/// overflow of six figures and buries the real finding.
Widget host(WebworkAppState state, [Widget child = const WebworkShell()]) =>
    MaterialApp(
      builder: scaled,
      home: WebworkAppScope(
        state: state,
        child: Scaffold(body: SafeArea(child: child)),
      ),
    );

// ── The sweep ──────────────────────────────────────────────────────────────

/// Every error the framework reported during the current pump, in full.
///
/// `tester.takeException()` hands back the exception alone, and an overflow's
/// exception is one line — "overflowed by 19 pixels on the right". The widget
/// that overflowed is in the *details* the framework reported with it, which
/// the binding prints only when the test does not consume the exception. So
/// the details are kept as they arrive and quoted when the pump fails.
final List<FlutterErrorDetails> _reported = [];

/// Fails if the framework reported anything since the last check, quoting
/// every report in full, and clears the slate. [at] says where in the pump
/// the check is made.
void expectNothingReported(WidgetTester tester, String at) {
  final error = tester.takeException();
  final details = _reported.map((d) => d.toString()).join('\n');
  _reported.clear();
  expect(error, isNull, reason: 'overflowed at $at:\n$details');
}

/// Registers one `testWidgets` per axis — the five sizes, then the narrowest
/// at double text scale — so a failure names the surface, the width and the
/// scale it broke at rather than just the first one that did.
void sweep(
  String id,
  String description,
  Future<void> Function(WidgetTester tester, Size size) body,
) {
  for (final axis in _axes) {
    testWidgets('$id: $description @ ${axis.name}', (tester) async {
      final size = axis.size;
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      _textScaler = axis.scaler;
      addTearDown(() => _textScaler = TextScaler.noScaling);
      final previous = FlutterError.onError;
      _reported.clear();
      FlutterError.onError = (details) {
        _reported.add(details);
        previous?.call(details);
      };
      addTearDown(() => FlutterError.onError = previous);

      await body(tester, size);

      expectNothingReported(
        tester,
        '${axis.name} (${size.width.toInt()}×${size.height.toInt()}, '
        'text ×${axis.scaler.scale(1).toStringAsFixed(1)})',
      );
    });
  }
}

/// How wide a panel is hosted when it is swept on its own: the drawer's
/// width, or the window's where the window is narrower.
double panelWidth(Size size) => math.min(size.width, 320);

/// Hosts [panel] at the width the shell gives a panel.
Widget panelHost(WebworkAppState state, Size size, Widget panel) => host(
  state,
  Align(
    alignment: Alignment.topLeft,
    child: SizedBox(width: panelWidth(size), child: panel),
  ),
);

/// Drives every vertical scrollable of [surface] to its end, a part of a
/// screen at a time, and then requires [reaches] to be there.
///
/// A `ListView` builds what is in the viewport and a little beyond. Pumping a
/// surface without scrolling it lays out its first screenful, and an overflow
/// below the fold is an overflow nobody has looked for; the smaller the
/// window, the more of the surface that is. So the surface is walked, in
/// steps smaller than the viewport, and every step is checked.
///
/// [reaches] is what makes the walk mean something. A surface that drew
/// nothing has no overflow either, and would pass.
Future<void> driveToEnd(
  WidgetTester tester,
  Finder surface, {
  required Finder reaches,
  required String at,
  bool mayFit = false,
}) async {
  expect(surface, findsOneWidget, reason: 'the surface is not there at $at');
  final scrollables = find
      .descendant(
        of: surface,
        matching: find.byType(Scrollable),
        matchRoot: true,
      )
      .evaluate()
      .toList();
  var driven = 0;
  for (final element in scrollables) {
    if (!element.mounted) continue;
    final scrollable = (element as StatefulElement).state as ScrollableState;
    if (axisDirectionToAxis(scrollable.axisDirection) != Axis.vertical) {
      continue;
    }
    final position = scrollable.position;
    if (position.maxScrollExtent <= 0) continue;
    driven++;
    // Bounded, because an extent that kept growing would otherwise never end.
    for (var step = 0; step < 400; step++) {
      if (position.pixels >= position.maxScrollExtent) break;
      position.jumpTo(
        math.min(
          position.pixels + position.viewportDimension / 2,
          position.maxScrollExtent,
        ),
      );
      await tester.pump();
      expectNothingReported(tester, '$at, ${position.pixels.round()} px down');
    }
    expect(
      position.pixels,
      position.maxScrollExtent,
      reason: 'the end was not reached at $at',
    );
  }
  // [mayFit] is for a dialog, which scrolls at the small sizes and fits at
  // the large ones. A panel with a tall fixture always has a fold.
  if (!mayFit) {
    expect(
      driven,
      greaterThan(0),
      reason:
          'nothing scrolled at $at: the fixture is too short to have a '
          'fold, so the walk proved nothing',
    );
  }
  expect(
    reaches,
    findsWidgets,
    reason: 'the bottom of the surface was not drawn at $at',
  );
}

/// How many sections the tall fixtures hold: enough to pass the fold at the
/// tallest size in the sweep.
const tallCount = 60;

String tallId(int n) =>
    '00000000-0000-4000-8000-0000000001${n.toString().padLeft(2, '0')}';

String tallHeadline(int n) =>
    'Appendix ${n + 1} — a worked example of '
    'conflict-aware merge over a partitioned replica';

/// A document whose tree, table of contents and search results each run to
/// several screens.
WebworkDocument tallDocument() {
  final d = WebworkDocument.of(
    rootId: idRoot,
    sections: [
      WebworkSection(
        id: idRoot,
        headline: 'The Distributed Systems Handbook, Second Edition',
        type: WebworkSectionType.container,
        children: [
          for (var n = 0; n < tallCount; n++)
            WebworkChild(ref: WebworkRef(sectionId: tallId(n))),
        ],
      ),
    ],
  );
  for (var n = 0; n < tallCount; n++) {
    d.attachSection(text(tallId(n), tallHeadline(n), 'Appendix body $n.'));
  }
  return d;
}

const idTasks = '00000000-0000-4000-8000-000000000201';

/// A document whose one task list runs to several screens of the Boards area.
WebworkDocument taskDocument() {
  final d = WebworkDocument.of(
    rootId: idRoot,
    sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Operations',
        type: WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef(sectionId: idTasks))],
      ),
      WebworkSection(
        id: idTasks,
        headline: 'Everything that has to happen before the release',
        type: WebworkSectionType.todo,
        content: {
          'items': [
            for (var n = 0; n < tallCount; n++)
              {
                // Padded, so the order of the ids is the order of the numbers.
                'id': 'task-${n.toString().padLeft(2, '0')}',
                'title':
                    'Task ${n + 1} — verify the replicated cluster '
                    'recovers from a partition without operator action',
                'status': 'not-started',
                'priority': 'high',
              },
          ],
        },
      ),
    ],
  );
  return d;
}

/// An annotation controller whose folder holds a comment on every section of
/// [tallDocument], and thirty on the first.
Future<WebworkAnnotationController> annotatedFolder(String locator) async {
  final scope = WebworkAnnotationScope.forDocument(locator);
  final store = WebworkSidecarAnnotationStore(
    scope: scope,
    medium: TomMemoryBundleMedium(),
  );
  await store.load();
  final at = DateTime.utc(2026, 9, 30, 9);
  for (var n = 0; n < tallCount; n++) {
    await store.addComment(
      tallId(n),
      WebworkComment(
        id: 'remark-$n',
        created: at,
        author: 'a-reviewer-with-a-long-account-name',
        body:
            'Remark ${n + 1}: the second paragraph contradicts the table '
            'above it, and one of the two has to change.',
      ),
    );
  }
  for (var n = 0; n < 30; n++) {
    await store.addComment(
      tallId(0),
      WebworkComment(
        id: 'thread-$n',
        created: at.add(Duration(minutes: n + 1)),
        author: 'a-reviewer-with-a-long-account-name',
        body:
            'Thread entry ${n + 1}, which is long enough to wrap onto a '
            'second line at the width a panel has.',
      ),
    );
  }
  final controller = WebworkAnnotationController(
    settings: WebworkCollaborationSettings(),
    identity: TomIdentity(authorId: 'sweep', displayName: 'Sweep'),
    createStore: (scope, backend, form) => WebworkAnnotationStoreResult(store),
  );
  await controller.retain(locator);
  return controller;
}

/// Opens both documents and reveals a deep leaf section, which is the state
/// that makes every field of the chrome simultaneously wide.
void populate(WebworkAppState state) {
  state.workspace.openDocument(opened(longLocator));
  state.workspace.openDocument(opened(otherLocator));
  state.workspace.openSection(locator: longLocator, sectionId: idLeaf);
}

/// Hosts a button that opens [open] — the only honest way to exercise a dialog
/// helper, because the helper's first act is a scope lookup from the *calling*
/// context and its second is to mount a route above that scope.
Widget launcher(
  WebworkAppState state,
  Future<void> Function(BuildContext context) open,
) => MaterialApp(
  builder: scaled,
  home: WebworkAppScope(
    state: state,
    child: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: ElevatedButton(
            key: const Key('qr8-launch'),
            onPressed: () => open(context),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ),
);

Future<void> tapLauncher(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('qr8-launch')));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => TestWidgetsFlutterBinding.ensureInitialized());

  // ───────────────────────────────────────────────────────────────────────
  group('A the three woneprp12 regressions', () {
    sweep(
      'QR8-1',
      'the status line survives a long locator, a long headline and the '
          'longest sync label at once',
      (tester, size) async {
        final state = buildState();
        addTearDown(state.dispose);
        await tester.pumpWidget(host(state, const WebworkStatusLine()));
        populate(state);
        await tester.pump();

        expect(find.byType(WebworkStatusLine), findsOneWidget);
      },
    );

    sweep(
      'QR8-2',
      'the merge view decision bar fits however narrow the detail column is',
      (tester, size) async {
        final state = buildState(loud: false);
        addTearDown(state.dispose);
        await tester.pumpWidget(
          launcher(state, (context) => showWebworkMergeView(context)),
        );
        state.workspace.openDocument(opened(longLocator));
        state.sync.recordConflicts(longLocator, [conflict()]);
        await tester.pump();
        await tapLauncher(tester);

        expect(find.byKey(const Key('tom-merge-confirm')), findsOneWidget);
      },
    );

    sweep(
      'QR8-3',
      'clicking a conflicted indicator opens the merge view, which resolves '
          'the app scope from its own route',
      (tester, size) async {
        final state = buildState(loud: false);
        addTearDown(state.dispose);
        await tester.pumpWidget(host(state));
        state.workspace.openDocument(opened(longLocator));
        state.sync.recordConflicts(longLocator, [conflict()]);
        await tester.pump();

        // The per-document indicator lives in the status line on desktop and
        // is icon-only on the phone strip; either way it is the same widget
        // with the same key, and tapping it is the whole point.
        // Desktop shows the document's own indicator (one document open, so no
        // rollup); the phone strip, with no tab open, shows the workspace one.
        final indicator = find.byWidgetPredicate(
          (w) =>
              w.key == Key('webwork-sync-indicator-$longLocator') ||
              w.key == const Key('webwork-sync-indicator'),
        );
        expect(indicator, findsWidgets);
        await tester.tap(indicator.first, warnIfMissed: false);
        await tester.pumpAndSettle();

        expect(find.byType(WebworkMergeView), findsOneWidget);
      },
    );
  });

  // ───────────────────────────────────────────────────────────────────────
  group('B the shell surfaces', () {
    sweep('QR8-4', 'the populated shell lays out', (tester, size) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      populate(state);
      await tester.pump();
    });

    sweep('QR8-5', 'the populated shell with two panes lays out', (
      tester,
      size,
    ) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      populate(state);
      state.workspace.openSection(
        locator: otherLocator,
        sectionId: idChapter,
        split: true,
      );
      await tester.pump();
    });

    for (final area in WebworkActivityArea.values) {
      sweep('QR8-6-${area.name}', 'the ${area.name} activity area lays out', (
        tester,
        size,
      ) async {
        final state = buildState();
        addTearDown(state.dispose);
        await tester.pumpWidget(host(state));
        populate(state);
        state.workspace.setActivityArea(area);
        await tester.pump();
      });
    }

    // `takeException()` sees a main-axis overflow and nothing else: a bar of
    // fixed height whose one line of text grew taller than it does not throw,
    // it paints the text over whatever is above. So the bars are held to a
    // second rule — every text in a bar lies inside the bar — which is what a
    // fixed `height:` broke at double text scale (woneqrc7).
    sweep('WONEQRC7-38', 'every text in a bar lies inside its bar', (
      tester,
      size,
    ) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      populate(state);
      await tester.pump();

      final bars = <String, Finder>{
        'status line': find.byType(WebworkStatusLine),
        'compact status': find.byKey(const Key('webwork-compact-status')),
        'tab row': find.byKey(const Key('webwork-tab-row')),
      };
      var checked = 0;
      for (final entry in bars.entries) {
        if (entry.value.evaluate().isEmpty) continue;
        final bar = tester.getRect(entry.value.first);
        final texts = find.descendant(
          of: entry.value.first,
          matching: find.byType(Text),
        );
        for (final text in texts.evaluate()) {
          final rect = tester.getRect(find.byWidget(text.widget));
          expect(
            bar.top <= rect.top && rect.bottom <= bar.bottom + 0.5,
            isTrue,
            reason:
                '"${(text.widget as Text).data}" spans '
                '${rect.top.round()}–${rect.bottom.round()} px, outside the '
                '${entry.key} (${bar.top.round()}–${bar.bottom.round()} px) '
                'at $size',
          );
          checked++;
        }
      }
      expect(checked, greaterThan(0), reason: 'no bar text was checked');
    });

    sweep('QR8-7', 'the icon bar lays out in both densities', (
      tester,
      size,
    ) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        host(
          state,
          const Column(
            children: [
              WebworkIconBar(),
              Divider(height: 1),
              WebworkIconBar(compact: true),
            ],
          ),
        ),
      );
      populate(state);
      await tester.pump();
    });

    sweep('QR8-8', 'the section editor lays out over a four-rung breadcrumb', (
      tester,
      size,
    ) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      populate(state);
      await tester.pump();

      expect(find.byType(WebworkSectionEditor), findsWidgets);
    });

    sweep(
      'QR8-9',
      'the explorer, search and TOC panels lay out at drawer width',
      (tester, size) async {
        final state = buildState();
        addTearDown(state.dispose);
        await tester.pumpWidget(
          host(
            state,
            const Row(
              children: [
                Expanded(child: WebworkExplorerPanel()),
                Expanded(child: WebworkSearchPanel()),
                Expanded(child: WebworkTocPanel()),
              ],
            ),
          ),
        );
        populate(state);
        await tester.pump();
      },
    );

    sweep('QR8-10', 'the settings panel lays out, both tabs', (
      tester,
      size,
    ) async {
      final annotations = pinnedAnnotations();
      final state = buildState(
        annotations: annotations,
        diagnosticsLog: _StoppedLog(),
        settingsFull: true,
      );
      addTearDown(state.dispose);
      addTearDown(annotations.dispose);
      await tester.pumpWidget(host(state, const WebworkSettingsPanel()));
      populate(state);
      await tester.pumpAndSettle();
      // My settings opens first; its last group on this build.
      await driveToEnd(
        tester,
        find.byKey(const Key('webwork-settings-panel')),
        reaches: find.byKey(const Key('webwork-settings-collaboration')),
        at: '$size, my settings',
      );
      // Where both labels do not fit the tab bar scrolls (wonetestb12), so
      // the device tab is brought into view first, as a reader would.
      final deviceTab = find.byKey(const Key('webwork-settings-tab-device'));
      await tester.ensureVisible(deviceTab);
      await tester.pumpAndSettle();
      await tester.tap(deviceTab);
      await tester.pumpAndSettle();
      expectNothingReported(tester, '$size, switching to this device');
      // The device tab is short enough to fit in two columns on a wide page
      // (D4 §5, wonetestb12), so it need not have a fold there.
      await driveToEnd(
        tester,
        find.byKey(const Key('webwork-settings-panel')),
        reaches: find.byKey(const Key('webwork-settings-diagnostics')),
        at: '$size, this device',
        mayFit: true,
      );
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('E every scrollable surface, walked to its end', () {
    sweep('QR8-20', 'the explorer, to the last row of its tree', (
      tester,
      size,
    ) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        panelHost(state, size, const WebworkExplorerPanel()),
      );
      state.workspace.openDocument(opened(longLocator, tallDocument()));
      await tester.pump();

      await driveToEnd(
        tester,
        find.byKey(const Key('webwork-explorer')),
        reaches: find.text(tallHeadline(tallCount - 1)),
        at: '$size',
      );
    });

    sweep('QR8-21', 'the table of contents, to its last entry', (
      tester,
      size,
    ) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(panelHost(state, size, const WebworkTocPanel()));
      state.workspace.openDocument(opened(longLocator, tallDocument()));
      state.workspace.openSection(locator: longLocator, sectionId: tallId(0));
      await tester.pump();

      await driveToEnd(
        tester,
        find.byKey(const Key('webwork-toc')),
        reaches: find.text(tallHeadline(tallCount - 1)),
        at: '$size',
      );
    });

    sweep('QR8-22', 'the search results, to the last hit', (
      tester,
      size,
    ) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        panelHost(state, size, const WebworkSearchPanel()),
      );
      state.workspace.openDocument(opened(longLocator, tallDocument()));
      await tester.pump();
      await tester.enterText(
        find.byKey(const Key('webwork-search-field')),
        'Appendix',
      );
      await tester.pump();

      // The hits come in the index's order, which is not the document's.
      final hits = state.search.query(
        const WebworkSearchQuery(text: 'Appendix'),
      );
      expect(hits, hasLength(tallCount));
      await driveToEnd(
        tester,
        find.byType(WebworkSearchPanel),
        reaches: find.text(hits.last.headline),
        at: '$size',
      );
    });

    sweep('QR8-23', 'the Boards area, to its last todo', (tester, size) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        panelHost(state, size, const WebworkBoardsPanel()),
      );
      state.workspace.openDocument(opened(longLocator, taskDocument()));
      await tester.pump();

      await driveToEnd(
        tester,
        find.byKey(const Key('webwork-boards-list')),
        reaches: find.byKey(
          const Key('webwork-boards-todo-task-${tallCount - 1}'),
        ),
        at: '$size',
      );
    });

    sweep('QR8-24', 'the Collaboration area, to its last annotated section', (
      tester,
      size,
    ) async {
      final annotations = (await tester.runAsync(
        () => annotatedFolder(longLocator),
      ))!;
      final state = buildState(annotations: annotations);
      addTearDown(state.dispose);
      addTearDown(annotations.dispose);
      await tester.pumpWidget(
        panelHost(state, size, const WebworkCollaborationPanel()),
      );
      state.workspace.openDocument(opened(longLocator, tallDocument()));
      await tester.pump();

      await driveToEnd(
        tester,
        find.byKey(const Key('webwork-collaboration')),
        reaches: find.textContaining(tallHeadline(tallCount - 1)),
        at: '$size',
      );
    });

    sweep('QR8-25', 'the annotation panel, to the last comment of a thread', (
      tester,
      size,
    ) async {
      final annotations = (await tester.runAsync(
        () => annotatedFolder(longLocator),
      ))!;
      final state = buildState(annotations: annotations);
      addTearDown(state.dispose);
      addTearDown(annotations.dispose);
      state.workspace.openDocument(opened(longLocator, tallDocument()));
      await tester.pumpWidget(
        panelHost(
          state,
          size,
          WebworkSectionAnnotationPanel(
            documentLocator: longLocator,
            sectionId: tallId(0),
          ),
        ),
      );
      await tester.pump();

      await driveToEnd(
        tester,
        find.byKey(const Key('webwork-section-annotations')),
        reaches: find.byKey(const Key('webwork-comment-thread-29')),
        at: '$size',
      );
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('C the phone-only surfaces, opened the way a user opens them', () {
    /// Phone-only: the drawer and the details sheet exist in the phone shell
    /// alone, so they are swept at the phone sizes and skipped elsewhere. A
    /// forced pump at desktop width would be testing a configuration that
    /// cannot ship.
    bool isPhone(Size size) =>
        webworkLayoutModeFor(size) == WebworkLayoutMode.phone;

    sweep('QR8-11', 'the hamburger drawer lays out', (tester, size) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      populate(state);
      await tester.pump();
      if (!isPhone(size)) return;

      await tester.tap(find.byIcon(Icons.menu));
      await tester.pumpAndSettle();
      expect(find.byType(Drawer), findsOneWidget);
    });

    sweep('QR8-12', 'the details sheet lays out', (tester, size) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      populate(state);
      await tester.pump();
      if (!isPhone(size)) return;

      await tester.tap(find.byTooltip('Details'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('webwork-details-sync')), findsOneWidget);
    });

    sweep('QR8-26', 'the W9 document switcher lays out', (tester, size) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      populate(state);
      await tester.pump();
      if (!isPhone(size)) return;

      await tester.tap(find.byKey(const Key('webwork-overlay-switch')));
      await tester.pumpAndSettle();
      await driveToEnd(
        tester,
        find.byKey(const Key('webwork-switcher')),
        reaches: find.byKey(const Key('webwork-switcher-open')),
        at: '$size',
        mayFit: true,
      );
    });

    sweep('QR8-27', 'the W8 cluster as a row, in each corner', (
      tester,
      size,
    ) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(host(state));
      populate(state);
      await tester.pump();
      if (!isPhone(size)) return;

      state.workspace.setOverlayArrangement(WebworkOverlayArrangement.row);
      for (final corner in WebworkOverlayCorner.values) {
        state.workspace.setOverlayCorner(corner);
        await tester.pump();
        for (final id in ['menu', 'switch', 'new']) {
          final rect = tester.getRect(find.byKey(Key('webwork-overlay-$id')));
          final screen = Offset.zero & size;
          expect(
            screen.contains(rect.topLeft) &&
                screen.contains(rect.bottomRight - const Offset(1, 1)),
            isTrue,
            reason: '$id in $corner at $size: $rect is off screen',
          );
        }
      }
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group('D the W10–W13 dialogs, through their real entry points', () {
    sweep('QR8-13', 'W10 create-document', (tester, size) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        launcher(
          state,
          (context) => showWebworkCreateDialog(
            context,
            formats: WebworkDocumentFormat.values.toSet(),
            pickLocation: (_) async => longLocator,
          ),
        ),
      );
      await tapLauncher(tester);

      // The fullest W10: a long place chosen, and the KDBX key step open.
      await tester.ensureVisible(
        find.byKey(const Key('webwork-create-location')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-create-location')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const Key('webwork-create-key-own')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-create-key-own')));
      await tester.pumpAndSettle();
      await driveToEnd(
        tester,
        find.byType(AlertDialog),
        reaches: find.byKey(const Key('webwork-create-remember')),
        at: '$size',
        mayFit: true,
      );
      expect(find.byKey(const Key('webwork-create-confirm')), findsOneWidget);
    });

    sweep('QR8-14', 'W11 key prompt', (tester, size) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        launcher(
          state,
          (context) => showTomKeyDialog(
            context,
            locator: longLocator,
            reason:
                'None of the configured keys opens this container, so the '
                'sync cycle is paused before merge.',
          ),
        ),
      );
      await tapLauncher(tester);

      expect(find.byKey(const Key('tom-key-confirm')), findsOneWidget);
    });

    sweep('QR8-15', 'the D4 §4.5 dirty-close dialog', (tester, size) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        launcher(
          state,
          (context) => showWebworkDirtyDialog(context, longLocator),
        ),
      );
      await tapLauncher(tester);

      expect(find.text('Cancel'), findsOneWidget);
    });

    sweep('QR8-16', 'W13 strip-on-export warning', (tester, size) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        launcher(
          state,
          (context) => showWebworkStripWarning(
            context,
            [
              for (var i = 0; i < 8; i++)
                WebworkStrippedSection(
                  id: '1600000$i-0000-4000-8000-000000000000',
                  headline:
                      'Production database credentials for the '
                      'replicated cluster #$i',
                ),
            ],
            target: longLocator,
            originalKeepsThem: true,
          ),
        ),
      );
      await tapLauncher(tester);

      await driveToEnd(
        tester,
        find.byType(AlertDialog),
        reaches: find.textContaining('replicated cluster #7'),
        at: '$size',
        mayFit: true,
      );
    });

    sweep('QR8-17', 'the D5 §5 merge view over an annotation conflict', (
      tester,
      size,
    ) async {
      final state = buildState(loud: false);
      addTearDown(state.dispose);
      await tester.pumpWidget(
        launcher(state, (context) => showWebworkMergeView(context)),
      );
      state.workspace.openDocument(opened(longLocator));
      state.sync.recordConflicts(longLocator, [
        conflict(),
        conflict(sectionId: idLeaf),
      ]);
      await tester.pump();
      await tapLauncher(tester);

      expect(find.byType(WebworkMergeView), findsOneWidget);
    });

    sweep('QR8-18', 'the D9 §6.2 iCalendar source dialog', (
      tester,
      size,
    ) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        launcher(
          state,
          (context) =>
              showWebworkICalSourceDialog(context, pickFile: () async => null),
        ),
      );
      await tapLauncher(tester);

      expect(
        find.byKey(const Key('webwork-ical-source-continue')),
        findsOneWidget,
      );
    });

    // The tallest legitimate content in the app: the report grows one line per
    // defect in a file the user did not write, so its height is bounded by
    // nothing this package controls — which is the case this sweep exists for.
    sweep('QR8-19', 'the D9 §6.2 iCalendar import review', (
      tester,
      size,
    ) async {
      final state = buildState();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        launcher(
          state,
          (context) => showWebworkICalImportReview(context, _noisyImportPlan()),
        ),
      );
      await tapLauncher(tester);

      expect(find.byKey(const Key('webwork-ical-review')), findsOneWidget);
      await driveToEnd(
        tester,
        find.byKey(const Key('webwork-ical-review')),
        // The last line of the report: the last component it could not read.
        reaches: find.textContaining('unreadable-component-7'),
        at: '$size',
        mayFit: true,
      );
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  group(
    'F every other dialog helper, through its real entry point (woneqrc7)',
    () {
      /// One sweep per helper: a launcher over a populated state, the helper
      /// opened by a tap, and [reaches] required on screen so a dialog that
      /// drew nothing cannot pass. [prepare] runs between the pump and the tap
      /// for helpers that read the workspace.
      void dialog(
        String id,
        String name,
        Future<void> Function(BuildContext context, WebworkAppState state)
        open, {
        Finder Function()? reaches,
        Future<void> Function(WidgetTester tester, WebworkAppState state)?
        prepare,
        WebworkAppState Function()? state,
      }) {
        sweep(id, name, (tester, size) async {
          final app = state?.call() ?? buildState();
          addTearDown(app.dispose);
          await tester.pumpWidget(
            launcher(app, (context) => open(context, app)),
          );
          populate(app);
          await tester.pump();
          await prepare?.call(tester, app);
          await tapLauncher(tester);
          expect(
            reaches?.call() ?? find.byType(Dialog),
            findsWidgets,
            reason: '$name drew nothing at $size',
          );
        });
      }

      final longReason =
          'None of the configured keys opens this container, so '
          'the sync cycle is paused before merge; the last attempt reported '
          '"$longLocator: permission denied".';
      final longLines = [
        for (var i = 0; i < 8; i++)
          'Line ${i + 1}: ${longHeadline.toLowerCase()} — $longLocator',
      ];

      dialog(
        'WONEQRC7-5',
        'showWebworkAddCategoryDialog',
        (context, _) => showWebworkAddCategoryDialog(context),
      );

      /// D13 §12.5: a run started from the shell is docked in its session's
      /// tab of the trail view, not shown as a dialog — so it is swept there,
      /// in a trail view taking half the window.
      void docked(
        String id,
        String name,
        void Function(BuildContext context) start,
        String sessionId,
      ) {
        sweep(id, name, (tester, size) async {
          final app = buildState();
          addTearDown(app.dispose);
          await tester.pumpWidget(
            MaterialApp(
              builder: scaled,
              home: WebworkAppScope(
                state: app,
                child: Scaffold(
                  body: Builder(
                    builder: (context) => Column(
                      children: [
                        Expanded(
                          child: Center(
                            child: ElevatedButton(
                              key: const Key('qr8-launch'),
                              onPressed: () => start(context),
                              child: const Text('open'),
                            ),
                          ),
                        ),
                        Expanded(
                          child: TomAiTrailView(controller: app.aiTrail),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          populate(app);
          await tester.pump();
          await tapLauncher(tester);
          expect(
            find.byKey(Key('tom-ai-trail-dock-$sessionId')),
            findsOneWidget,
            reason: '$name drew nothing at $size',
          );
        });
      }

      docked(
        'WONEQRC7-6',
        'startWebworkAgentRun (docked)',
        (context) => startWebworkAgentRun(
          context,
          locator: longLocator,
          sectionId: idLeaf,
        ),
        llmChatSession,
      );

      for (final action in WebworkAiAction.values) {
        if (action == WebworkAiAction.agent) continue;
        docked(
          'WONEQRC7-7-${action.name}',
          'startWebworkAiAction(${action.name}) (docked)',
          (context) => startWebworkAiAction(
            context,
            locator: longLocator,
            sectionId: idLeaf,
            action: action,
          ),
          llmDefaultSession,
        );
      }

      dialog(
        'WONEQRC7-8',
        'showWebworkAiInstallDialog',
        (context, app) => showWebworkAiInstallDialog(context, app.ai),
        state: () => buildState(
          ai: WebworkAiController(
            serverInstall: WebworkAiServerInstall(
              isNeeded: () => true,
              explanationUrl:
                  'https://git.a-very-long-enterprise-hostname.'
                  'example.com/al-the-bear/webwork/wiki/installing-the-local-'
                  'model-server-on-a-workstation',
              run: (onProgress) async {
                for (final line in longLines) {
                  onProgress(line);
                }
                return longReason;
              },
            ),
          ),
        ),
      );

      dialog(
        'WONEQRC7-9',
        'showWebworkAnnotationsDialog',
        (context, app) => showWebworkAnnotationsDialog(
          context,
          app: app,
          locator: longLocator,
          section: tallDocument().sections[tallId(0)]!,
        ),
        reaches: () => find.byKey(const Key('webwork-annotations-dialog')),
      );

      dialog(
        'WONEQRC7-10',
        'showWebworkAuditViewer',
        (context, app) => showWebworkAuditViewer(context, app.audit),
        prepare: (tester, app) async {
          app.audit.append([
            for (var i = 0; i < 12; i++)
              AgentAuditEntry(
                op: i.isEven ? 'replaceSection' : 'webwork_run_script',
                targetId: tallId(i),
                locator: longLocator,
                entry: AgentAuditEntryPoint.values[i % 3],
                scopeId: 'scope-with-a-long-name-$i',
                allowed: i % 3 != 0,
                denyReason: i % 3 == 0 ? longReason : null,
                appliedAt: DateTime.utc(2026, 9, 30, 9, i),
                toolName: 'webwork_update_section_with_a_long_tool_name',
                programId: i.isOdd ? tallId(i) : null,
                programSha256: i.isOdd ? 'a' * 64 : null,
                outcome: AgentAuditOutcome.values[i % 3],
                mutationCount: i,
              ),
          ]);
          await tester.pump();
        },
      );

      dialog(
        'WONEQRC7-11',
        'showWebworkBackendMigration',
        (context, app) => showWebworkBackendMigration(
          context,
          app.annotations!,
          WebworkAnnotationScope.forDocument(longLocator),
          heldSections: () => {for (var n = 0; n < tallCount; n++) tallId(n)},
        ),
        state: () => buildState(annotations: pinnedAnnotations()),
      );

      dialog(
        'WONEQRC7-12',
        'showWebworkDirtyDialog, listing eight unsaved sections',
        (context, _) => showWebworkDirtyDialog(
          context,
          longLocator,
          unsavedSections: [for (var n = 0; n < 8; n++) tallHeadline(n)],
        ),
        reaches: () => find.text('Cancel'),
      );

      dialog(
        'WONEQRC7-13',
        'showWebworkDocumentProperties',
        (context, app) =>
            showWebworkDocumentProperties(context, app, longLocator),
      );

      dialog(
        'WONEQRC7-14',
        'showWebworkDocumentSwitcher',
        (context, _) => showWebworkDocumentSwitcher(context),
        reaches: () => find.byKey(const Key('webwork-switcher')),
      );

      dialog(
        'WONEQRC7-15',
        'showWebworkExtractDialog over a sixty-item task list',
        (context, _) => showWebworkExtractDialog(
          context,
          section: taskDocument().sections[idTasks]!,
          anchor: 'task-00',
        ),
      );

      dialog(
        'WONEQRC7-16',
        'showWebworkForgetLocationDialog with pending commits and overrides',
        (context, _) => showWebworkForgetLocationDialog(
          context,
          traces: TomLocationTraces(
            location: longLocator,
            unpushed: [
              for (var n = 0; n < 3; n++)
                TomPendingCommit(
                  sequence: n,
                  locator: n.isEven ? longLocator : otherLocator,
                  changeset: TomChangeset(),
                  baseHead: 'f3a9c1d2e4b5',
                  version: 1,
                  queuedAt: DateTime.utc(2026, 9, 30, 9, n),
                  message: longHeadline,
                ),
            ],
            keyOverrides: [longLocator, otherLocator],
          ),
          displayName: longHeadline,
        ),
        reaches: () => find.text('Keep'),
      );

      dialog(
        'WONEQRC7-17',
        'showWebworkFormattingSheet',
        (context, _) => showWebworkFormattingSheet(context),
        reaches: () => find.byKey(const Key('webwork-format-sheet')),
      );

      dialog(
        'WONEQRC7-18',
        'showWebworkGitHubLocatorDialog',
        (context, _) => showWebworkGitHubLocatorDialog(
          context,
          title: 'Open a document from a GitHub repository by its locator',
          initial: longLocator,
          note: longReason,
        ),
      );

      dialog(
        'WONEQRC7-19',
        'showWebworkGitHubPlaceDialog',
        (context, _) => showWebworkGitHubPlaceDialog(
          context,
          title: 'Register a GitHub folder as a place to keep documents',
          note: longReason,
        ),
      );

      dialog(
        'WONECMPB25-S1',
        'showWebworkGitLocatorDialog, a folder repository',
        (context, _) => showWebworkGitLocatorDialog(
          context,
          title: 'Open a document from a git repository on this computer',
          initial: 'git:file:///Users/somebody/Documents/a-long-folder-name/'
              'another-folder/notes/#a-long-branch-name::plans/2026/'
              'a-document-with-a-long-name.webwork.zip',
          fixedRepository: true,
          note: longReason,
        ),
      );

      dialog(
        'WONECMPB25-S2',
        'showWebworkGitPlaceDialog',
        (context, _) => showWebworkGitPlaceDialog(
          context,
          title: 'Register a folder in a git repository as a place',
          initial: 'git:https://git.example.org/a-team-with-a-long-name/'
              'a-repository-with-a-long-name.git::',
          note: longReason,
        ),
      );

      dialog(
        'WONEQRC7-20',
        'showWebworkICalExportScopeDialog, every scope',
        (context, _) => showWebworkICalExportScopeDialog(
          context,
          scopes: WebworkICalExportScope.values,
        ),
      );

      dialog(
        'WONEQRC7-21',
        'showWebworkInlineDialog, a shared and a refused candidate',
        (context, _) {
          final document = deepDocument();
          return showWebworkInlineDialog(
            context,
            host: document.sections[idChapter]!,
            candidates: [
              WebworkInlineCandidate(
                ref: const WebworkRef.section(idLeaf),
                part: document.sections[idLeaf],
                refusal: null,
                sharedWith: [
                  for (var n = 0; n < 3; n++)
                    WebworkReferenceSite(
                      documentLocator: otherLocator,
                      sectionId: tallId(n),
                      headline: tallHeadline(n),
                      count: n + 1,
                    ),
                ],
                heldTwice: true,
              ),
              WebworkInlineCandidate(
                ref: const WebworkRef(
                  documentLocator: otherLocator,
                  sectionId: idPart,
                ),
                part: null,
                refusal: longReason,
                sharedWith: const [],
              ),
            ],
          );
        },
      );

      dialog(
        'WONEQRC7-22',
        'showWebworkIntegrateDialog over a library in another document',
        (context, _) {
          final library = deepDocument();
          final host = WebworkDocument.of(
            rootId: idRoot,
            sections: [
              WebworkSection(
                id: idRoot,
                headline: 'Notes',
                type: WebworkSectionType.container,
                children: const [
                  WebworkChild(
                    ref: WebworkRef(
                      documentLocator: otherLocator,
                      sectionId: idPart,
                    ),
                  ),
                  WebworkChild(
                    ref: WebworkRef(
                      documentLocator: otherLocator,
                      sectionId: idLeaf,
                    ),
                  ),
                ],
              ),
            ],
          );
          final resolver = WebworkOpenDocuments({
            longLocator: host,
            otherLocator: library,
          });
          return showWebworkIntegrateDialog(
            context,
            host: host,
            sources: webworkIntegrationSources(host, resolver: resolver),
            resolver: resolver,
            hostEncrypted: false,
            failureFor: (locator) => longReason,
          );
        },
      );

      dialog(
        'WONEQRC7-23',
        'showWebworkIntegratedNotSaved',
        (context, _) => showWebworkIntegratedNotSaved(context),
      );

      dialog(
        'WONEQRC7-24',
        'showWebworkIntegrationRefused',
        (context, _) => showWebworkIntegrationRefused(context, longReason),
      );

      dialog(
        'WONEQRC7-25',
        'showWebworkLocationNameDialog',
        (context, _) => showWebworkLocationNameDialog(
          context,
          title: 'Rename this location, which is shown in the Locations list',
          locator: longLocator,
          initial: longHeadline,
          action: 'Rename',
        ),
        reaches: () => find.byKey(const Key('webwork-location-name-dialog')),
      );

      dialog(
        'WONEQRC7-26',
        'showWebworkLocationPicker, both tiers',
        (context, _) => showWebworkLocationPicker(
          context,
          locations: const [
            TomStorageLocation(displayName: longHeadline, locator: longLocator),
            TomStorageLocation(displayName: '', locator: otherLocator),
            TomStorageLocation(
              displayName: 'Local',
              locator:
                  '/Users/a-reviewer-with-a-long-account-name/Documents/'
                  'webwork/library/second-brain',
            ),
          ],
          onForget: (context, locator) async => false,
          tiers: WebworkStorageTier.values,
        ),
        reaches: () => find.byType(BottomSheet),
      );

      dialog(
        'WONEQRC7-27',
        'showWebworkNewSectionDialog, password explained',
        (context, _) => showWebworkNewSectionDialog(context, kdbx: false),
      );

      dialog(
        'WONEQRC7-28',
        'showWebworkPendingOnExitDialog',
        (context, _) => showWebworkPendingOnExitDialog(
          context,
          pendingCommits: 128,
          undeliveredAnnotations: 37,
        ),
      );

      dialog(
        'WONEQRC7-29',
        'showWebworkPrintDialog, every target',
        (context, _) => showWebworkPrintDialog(
          context,
          sectionHeadline: longHeadline,
          available: WebworkPrintTarget.values.toSet(),
        ),
      );

      dialog(
        'WONEQRC7-30',
        'showWebworkSaveAsDialog, every format, passwords and unreadable parts',
        (context, _) => showWebworkSaveAsDialog(
          context,
          source: longLocator,
          formats: WebworkDocumentFormat.values.toSet(),
          passwordSections: 3,
          unreadableParts: 2,
          hasDefaultKey: true,
        ),
      );

      dialog(
        'WONEQRC7-31',
        'showWebworkSaveAsRefused',
        (context, _) => showWebworkSaveAsRefused(context, longReason),
      );

      dialog(
        'WONEQRC7-32',
        'showWebworkSaveWarnings, eight of them',
        (context, _) => showWebworkSaveWarnings(context, longLines),
        reaches: () => find.byKey(const Key('webwork-save-warnings')),
      );

      dialog(
        'WONEQRC7-33',
        'showWebworkScriptExecutionGrant',
        (context, app) => showWebworkScriptExecutionGrant(context, app.ai),
        reaches: () => find.byKey(const Key('webwork-script-execution-grant')),
      );

      dialog(
        'WONEQRC7-34',
        'showWebworkSectionPicker over two open documents',
        (context, app) => showWebworkSectionPicker(
          context,
          app: app,
          fromLocator: longLocator,
          host: app.workspace.documents[longLocator]!.sections[idChapter]!,
        ),
      );

      dialog(
        'WONEQRC7-35',
        'showWebworkStorageFailure',
        (context, _) => showWebworkStorageFailure(
          context,
          notice: TomDiagnosticNotice(
            operation: 'storage.save',
            fields: {'path': longLocator, 'cause': longReason},
            message: longReason,
            level: TomDiagnosticLevel.error,
          ),
          locator: longLocator,
          step: WebworkStorageStep.save,
          retryable: true,
        ),
        reaches: () => find.byKey(const Key('webwork-storage-failure')),
      );

      dialog(
        'WONEQRC7-36',
        'showWebworkStructureNotice, eight items',
        (context, _) => showWebworkStructureNotice(
          context,
          title: 'Nothing could be extracted from this selection',
          message: longReason,
          items: longLines,
        ),
        reaches: () => find.byKey(const Key('webwork-structure-notice')),
      );

      dialog(
        'WONEQRC7-37',
        'showTomTokenDialog, rejected, for a long host',
        (context, _) => showTomTokenDialog(
          context,
          host: 'git.a-very-long-enterprise-hostname.example.com',
          rejected: true,
        ),
      );

      dialog(
        'WONEQRC7-38',
        'showWebworkDirtyFileDialog, a long file name and ten changes',
        (context, _) => showWebworkDirtyFileDialog(
          context,
          'session-todo-archived.a-very-long-host-name.a-long-quest.todo.yaml',
          changes: [for (var n = 0; n < 10; n++) tallHeadline(n)],
        ),
        reaches: () => find.byKey(const Key('webwork-dirty-save')),
      );

      dialog(
        'WONEQRC7-40',
        'showWebworkLinkDialog',
        (context, _) => showWebworkLinkDialog(context),
        reaches: () => find.byKey(const Key('webwork-format-link-dialog')),
      );

      dialog(
        'WONEQRC7-41',
        'showWebworkColorDialog',
        (context, _) => showWebworkColorDialog(context, title: longHeadline),
        reaches: () => find.byKey(const Key('webwork-format-color-dialog')),
      );

      dialog(
        'WONEQRC7-39',
        'showTomAiTrailSheet, a long instruction, tool and result',
        (context, app) => showTomAiTrailSheet(context, app.aiTrail),
        state: () {
          final trails = LlmTrails();
          const run = 'r';
          trails
            ..record(
              'chat',
              const LlmRunStarted(purpose: 'agent', providerId: 'hosted-cli'),
              runId: run,
            )
            ..record(
              'chat',
              LlmUserPrompt(
                instruction: [
                  for (var n = 0; n < 12; n++) tallHeadline(n),
                ].join(' '),
              ),
              runId: run,
            )
            ..record(
              'chat',
              LlmToolCall(
                callId: 'c',
                name: 'webwork_update_section_with_a_very_long_tool_name',
                arguments: {
                  'headline': tallHeadline(3),
                  'sectionId': longLocator,
                },
              ),
              runId: run,
            )
            ..record(
              'chat',
              LlmToolResult(
                callId: 'c',
                isError: true,
                text: longLocator * 4,
                fullLength: longLocator.length * 4,
              ),
              runId: run,
            )
            // Ended: a running run's spinner never lets the sweep settle.
            ..record(
              'chat',
              LlmRunFailed(
                failure: _failure,
                outcome: LlmRunOutcome.failed,
                toolCalls: 1,
              ),
              runId: run,
            );
          return buildState(aiTrail: TomAiTrailController(trails: trails));
        },
        reaches: () => find.byKey(const Key('tom-ai-trail-sheet')),
      );
    },
  );

  // ───────────────────────────────────────────────────────────────────────
  test(
    'WONEQRC7-4: every public Future<…> showWebwork* helper under lib/src is '
    'pumped by this file',
    () {
      // Every top-level public helper returning a Future, however its return
      // type is spelled — `Future<void>`, `Future<List<X>?>`, split over lines.
      final declaration = RegExp(
        r'^Future<[^;{]*?>\s+(showWebwork\w+)\s*\(',
        multiLine: true,
      );
      final helpers = <String, String>{};
      for (final file
          in Directory('lib/src')
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))) {
        for (final match in declaration.allMatches(file.readAsStringSync())) {
          helpers[match.group(1)!] = file.path;
        }
      }
      expect(helpers, isNotEmpty, reason: 'the scan found no helper at all');

      final sweepSource = File(
        'test/qr8_shell_width_sweep_test.dart',
      ).readAsStringSync();
      final unswept = [
        for (final entry in helpers.entries)
          if (!RegExp('\\b${entry.key}\\b').hasMatch(sweepSource))
            '${entry.key} (${entry.value})',
      ]..sort();
      expect(
        unswept,
        isEmpty,
        reason:
            'dialog helpers this sweep does not pump — add a sweep for each, '
            'opened through the helper itself, never by pumping its widget: '
            '$unswept',
      );
    },
  );
}

/// A plan over a foreign export defective in every way at once: eight events
/// that each need a timezone assumption and each carry a property the codec
/// does not model, plus eight components it could not read at all.
WebworkICalImportPlan _noisyImportPlan() {
  final ics = StringBuffer('BEGIN:VCALENDAR\r\nVERSION:2.0\r\n');
  for (var i = 0; i < 8; i++) {
    ics
      ..write('BEGIN:VEVENT\r\n')
      ..write('UID:recurring-planning-meeting-$i@long.example.com\r\n')
      ..write('DTSTART;TZID=America/New_York:2026061${i}T090000\r\n')
      ..write('DTEND;TZID=America/New_York:2026061${i}T100000\r\n')
      ..write('SUMMARY:Quarterly planning review, session $i\r\n')
      ..write('ORGANIZER;CN=Alice Example:mailto:alice@long.example.com\r\n')
      ..write('END:VEVENT\r\n')
      ..write('BEGIN:VEVENT\r\n')
      ..write('UID:unreadable-component-$i@long.example.com\r\n')
      ..write('DESCRIPTION:neither DTSTART nor SUMMARY\r\n')
      ..write('END:VEVENT\r\n');
  }
  ics.write('END:VCALENDAR\r\n');

  final target = WebworkSection(
    id: idLeaf,
    headline: 'Team calendar',
    type: WebworkSectionType.calendar,
  );
  return WebworkICalImportPlan.compute(
    import: const WebworkICalendarCodec().decode(ics.toString()),
    target: target,
  );
}

const _failure = LlmFailure(classCode: 'failed', message: 'The run failed.');
