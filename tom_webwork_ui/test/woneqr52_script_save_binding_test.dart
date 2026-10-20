/// woneqr52 — the shell lends a script run its lifecycle's save and its list
/// of open documents (D32 §2.1, §2.2).
///
/// The host performs a script's `document.save()` through whatever the run
/// carries; this holds that the shell's controller carries the **lifecycle's**
/// save — the D3 path the Save button takes — by saving a real container and
/// reading it back, and that a run is told which other documents are open.
@Timeout(Duration(seconds: 60))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _idRoot = '00000000-0000-4000-8000-000000005261';
const _idScript = '00000000-0000-4000-8000-000000005262';

/// Edits the document inside the run's group, then calls the save the run
/// carries — what the D4rt host does once a run that asked to save has kept
/// its writes.
class _SavingHost implements WebworkScriptHost {
  WebworkScriptRun? seen;
  WebworkSaveResult? saved;

  @override
  bool get isAvailable => true;

  @override
  Future<WebworkScriptResult> run(WebworkScriptRun run) async {
    seen = run;
    await run.document.runGroupAsync('Run "Save me"', () async {
      run.document.updateHeadline(_idRoot, 'Saved by a script');
    });
    saved = await run.save!(run.documentLocator!);
    return WebworkScriptResult(
      record: ScriptRunRecord.fromResolution(
        webworkResolveScriptPermissions(
          profile: ScriptProfile.full,
          settings: ScriptingPermissionSet.empty,
          document: ScriptingPermissionSet.empty,
        ),
        runId: 'run-1',
        startedAt: DateTime.now().toUtc(),
        sourceHash: 'hash',
        status: ScriptRunStatus.ok,
        elapsed: Duration.zero,
      ),
      saved: saved,
    );
  }

  @override
  Future<WebworkScriptAnalysis> analyze(WebworkScriptSource source) async =>
      WebworkScriptAnalysis.clean;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('WONEQR52-U1: a script\'s save is the lifecycle\'s, and a run is told '
      'the other open documents', () async {
    final dir = Directory('build/woneqr52_save');
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);
    addTearDown(() => dir.deleteSync(recursive: true));
    final locator = '${dir.absolute.path}/home.webwork';
    const other = 'other.webwork';

    final keys = WebworkKeyController(
      provider: WebworkKeyProvider(),
      store: TomInMemoryKeyStore(),
    );
    final lifecycle = WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    );
    final host = _SavingHost();
    final state = WebworkAppState(
      workspace: WebworkWorkspaceController(),
      lifecycle: lifecycle,
      keys: keys,
      scripts: WebworkScriptController(host: host),
    );
    addTearDown(state.dispose);

    final document = WebworkDocument.of(rootId: _idRoot, sections: [
      WebworkSection(
        id: _idRoot,
        headline: 'Home',
        type: WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef(sectionId: _idScript))],
      ),
      WebworkSection(
        id: _idScript,
        headline: 'Save me',
        type: WebworkSectionType.script,
        content: {'language': 'dart', 'source': 'void main() {}'},
      ),
    ]);
    final open = await lifecycle.create(locator, document);
    state.workspace
      ..openDocument(open)
      ..openDocument(WebworkOpenDocument(
        locator: other,
        document: WebworkDocument.of(rootId: _idRoot, sections: [
          WebworkSection(
            id: _idRoot,
            headline: 'Other',
            type: WebworkSectionType.container,
          ),
        ]),
      ));

    final result = await state.scripts.run(
      document: document,
      locator: locator,
      section: document.sections[_idScript]!,
    );

    expect(result!.ok, isTrue);
    expect(host.seen!.openDocuments, [other],
        reason: 'the other open documents, not the run\'s own');
    expect(host.saved, isNotNull, reason: 'the lifecycle answered');
    expect(result.saved, same(host.saved));
    expect(document.dirty, isFalse, reason: 'a save marks the document clean');

    final reopened = await lifecycle.open(locator);
    expect(reopened.document.sections[_idRoot]!.headline, 'Saved by a script');

    // A locator nobody has open is not saved — and nothing is written.
    expect(await state.scripts.saveDocument!('nowhere.webwork'), isNull);
  });
}
