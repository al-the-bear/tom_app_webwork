/// woneqr50 items 1 and 2 — D12 §2.1 in the live Forge path.
///
/// `WebworkForgeModule.openUri` is what Forge asks before it reads a file as
/// text, so it is where a claim is made or not. It now claims by **what the
/// file is** — the extension selects a form and `WebworkDocumentFormat.probe`
/// must confirm it — so a mis-named file is declined there, and Forge keeps
/// it, rather than claimed and then failed.
///
/// What bytes cannot decide is whether a KDBX file is Webwork's: the markers
/// are encrypted. A real KeePass database named `*.webwork.kdbx` is claimed,
/// and once its key opens it the store refuses it as a foreign container; the
/// module turns that into a decline — no tab, no failure, a warning naming the
/// file and where it belongs — and keeps no key it was given for it.
///
/// Everything is driven through `openUri` / `openDocument` on a real Forge
/// `DefaultShellApi`, over files written to the workspace `ztmp`.
///
/// **Deadline.** Opening a KDBX container runs a key derivation.
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_forge_core/tom_forge_core.dart' show FileHandlingResult;
import 'package:tom_forge_ui/tom_forge_ui.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_forge/tom_webwork_forge.dart';
import 'package:tom_test_support/roots.dart';

const _idRoot = 'e0500000-0000-4000-8000-000000000001';
const _passphrase = 'woneqr50';

WebworkDocument _doc() => WebworkDocument.of(rootId: _idRoot, sections: [
      WebworkSection(
        id: _idRoot,
        headline: 'Handbook',
        type: WebworkSectionType.container,
      ),
    ]);

({DefaultShellApi shell, WebworkForgeModule module}) _host({
  GlobalKey<NavigatorState>? navigatorKey,
}) {
  final key = navigatorKey ?? GlobalKey<NavigatorState>();
  final shell = DefaultShellApi.withDefaults(
    fileSystemSeed: const {},
    appName: 'forge',
    navigatorKey: key,
  );
  final module = WebworkForgeModule(navigatorKey: key);
  (shell.modules as DefaultModuleRegistry).register(module);
  module.activate(shell);
  return (shell: shell, module: module);
}

List<NotificationItemView> _notices(DefaultShellApi shell) => [
      for (final item
          in (shell.notifications as DefaultNotificationManager).history.value)
        (message: item.message, severity: item.severity),
    ];

typedef NotificationItemView = ({
  String message,
  NotificationSeverity severity,
});

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 50));

/// A KeePass database as KeePass writes it: one entry with a title, a user
/// name and a password, and none of Webwork's meta data.
Future<Uint8List> _keePassDatabase() async {
  final credentials = Credentials(ProtectedValue.fromString(_passphrase));
  final file = KdbxFormat().create(credentials, 'Passwords');
  file.body.rootGroup.addEntry(KdbxEntry.create(file, file.body.rootGroup)
    ..setString(KdbxKeyCommon.TITLE, PlainValue('Mail'))
    ..setString(KdbxKeyCommon.USER_NAME, PlainValue('ana'))
    ..setString(
        KdbxKeyCommon.PASSWORD, ProtectedValue.fromString('s3cret')));
  return file.save();
}

/// [name] in [dir], with the host's separator: the locator the module
/// derives from a `file:` URI it is handed (`Uri.toFilePath`), so a key
/// registered under it and a document opened through the URI are one locator
/// on Windows too.
String _in(Directory dir, String name) =>
    '${dir.path}${Platform.pathSeparator}$name';

void main() {
  late Directory dir;
  late String bundle, zip, kdbx, keePass;
  late Map<String, String> misnamed;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    dir = tomWorkspaceZtmp().createTempSync('woneqr50-claim-');
    bundle = _in(dir, 'notes.webwork');
    zip = _in(dir, 'handbook.webwork.zip');
    kdbx = _in(dir, 'vault.webwork.kdbx');
    keePass = _in(dir, 'passwords.webwork.kdbx');

    final hosting = WebworkForgeHosting.fresh();
    await hosting.keys.registerOverride(
      kdbx,
      const TomKeyMaterial(passphrase: _passphrase),
    );
    final app = webworkForgeDefaultApp(hosting);
    for (final locator in [bundle, zip, kdbx]) {
      await app.lifecycle.save(
        WebworkOpenDocument(locator: locator, document: _doc()),
      );
    }
    app.dispose();
    File(keePass).writeAsBytesSync(await _keePassDatabase());

    final zipBytes = File(zip).readAsBytesSync();
    final kdbxBytes = File(kdbx).readAsBytesSync();
    // An ordinary archive: the Webwork ZIP with its manifest renamed, byte for
    // byte, in the local header and the central directory. The names are the
    // same length and a ZIP's checksums cover content, not names, so it is a
    // valid archive that holds no bundle manifest.
    final manifest = latin1.encode(WebworkBundleStore.manifestFileName);
    final renamed = latin1.encode('notwork.yaml');
    final ordinary = Uint8List.fromList(zipBytes);
    for (var i = 0; i + manifest.length <= ordinary.length; i++) {
      var hit = true;
      for (var j = 0; j < manifest.length && hit; j++) {
        hit = ordinary[i + j] == manifest[j];
      }
      if (hit) ordinary.setRange(i, i + renamed.length, renamed);
    }
    misnamed = {
      'an ordinary archive named .webwork.zip': 'archive.webwork.zip',
      'a KDBX container named .webwork.zip': 'container.webwork.zip',
      'a ZIP named .webwork.kdbx': 'bundle.webwork.kdbx',
      'a text file named .webwork.kdbx': 'notes.webwork.kdbx',
      'a file, not a directory, named .webwork': 'loose.webwork',
    };
    File('${dir.path}/archive.webwork.zip').writeAsBytesSync(ordinary);
    File('${dir.path}/container.webwork.zip').writeAsBytesSync(kdbxBytes);
    File('${dir.path}/bundle.webwork.kdbx').writeAsBytesSync(zipBytes);
    File('${dir.path}/notes.webwork.kdbx').writeAsStringSync('# not a vault\n');
    File('${dir.path}/loose.webwork').writeAsStringSync('rootId: x\n');
  });

  tearDownAll(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  group('WONEQR50-1 openUri claims by bytes', () {
    test('WONEQR50-1a: the three forms, confirmed by what is on disk, are '
        'claimed and open [1004]', () async {
      final h = _host();
      addTearDown(h.module.deactivate);
      await h.module.keys.registerOverride(
        kdbx,
        const TomKeyMaterial(passphrase: _passphrase),
        remember: false,
      );
      expect(h.module.openUri(Uri.directory(bundle)), isTrue);
      expect(h.module.openUri(Uri.file(zip)), isTrue);
      expect(h.module.openUri(Uri.file(kdbx)), isTrue);
      for (var i = 0; i < 200 && h.module.openEditors.length < 3; i++) {
        await _settle();
      }
      expect(h.module.openEditors.keys, unorderedEquals([bundle, zip, kdbx]));
    });

    test('WONEQR50-1b: a mis-named file is declined, and nothing is opened, '
        'notified or logged for it [1004]', () async {
      final h = _host();
      addTearDown(h.module.deactivate);
      for (final entry in misnamed.entries) {
        expect(
          h.module.openUri(Uri.file('${dir.path}/${entry.value}')),
          isFalse,
          reason: '${entry.key} — its name selects a form its content is not',
        );
      }
      expect(h.module.openUri(Uri.directory('${dir.path}/absent.webwork')),
          isFalse,
          reason: 'a path that does not exist is not a container');
      expect(h.module.openUri(Uri.file('${dir.path}/absent.webwork.zip')),
          isFalse);
      expect(
          h.module.openUri(Uri.parse('https://example.com/h.webwork.zip')),
          isFalse,
          reason: 'no local bytes to confirm the name with');
      await _settle();
      expect(h.module.openEditors, isEmpty);
      expect(_notices(h.shell), isEmpty,
          reason: 'declined, not claimed and then failed');
      expect(
        (h.shell.diagnostics as DefaultDiagnosticManager)
            .all
            .where((d) => d.source == 'webwork'),
        isEmpty,
      );
    });

    test('WONEQR50-1c: the claim and the editor\'s content check agree on '
        'every fixture [1004]', () {
      final editor = ForgeWebworkEditor(
        app: webworkForgeDefaultApp(WebworkForgeHosting.fresh()),
        documentLocator: zip,
      );
      addTearDown(() {
        final app = editor.app;
        editor.dispose();
        app.dispose();
      });
      for (final path in [
        zip,
        kdbx,
        keePass,
        for (final name in misnamed.values)
          if (!name.endsWith('.webwork')) '${dir.path}/$name',
      ]) {
        final claimed = webworkForgeClaim(Uri.file(path)) != null;
        final accepted = editor.canHandleContent(
                Uri.file(path), File(path).readAsBytesSync()) ==
            FileHandlingResult.accept;
        expect(claimed, accepted, reason: path);
      }
    });
  });

  group('WONEQR50-2 a KeePass database named .webwork.kdbx is declined', () {
    test('WONEQR50-2f: it is claimed by its bytes, and once its key opens it '
        'the module declines it: no tab, no failure, a warning naming the file '
        '[1004]', () async {
      final h = _host();
      addTearDown(h.module.deactivate);
      await h.module.keys.registerOverride(
        keePass,
        const TomKeyMaterial(passphrase: _passphrase),
        remember: false,
      );
      expect(h.module.openUri(Uri.file(keePass)), isTrue,
          reason: 'the markers are encrypted, so the bytes cannot decline it');
      for (var i = 0; i < 200 && _notices(h.shell).isEmpty; i++) {
        await _settle();
      }
      expect(h.module.openEditors, isEmpty);
      expect(h.shell.systemState.openEditors, isEmpty);
      final notice = _notices(h.shell).single;
      expect(notice.severity, NotificationSeverity.warning,
          reason: 'a decline is not a failed open');
      expect(notice.message, webworkForgeDeclinedMessage(keePass));
      expect(notice.message,
          allOf(contains('passwords.webwork.kdbx'), contains('KeePass')));
      expect(
        (h.shell.diagnostics as DefaultDiagnosticManager)
            .all
            .where((d) => d.source == 'webwork'),
        isEmpty,
        reason: 'nothing is wrong with the file; it is somebody else\'s',
      );
    });

    testWidgets('WONEQR50-2g: a key entered at the prompt for it is not kept '
        '[1004]', (tester) async {
      final navigatorKey = GlobalKey<NavigatorState>();
      final h = _host(navigatorKey: navigatorKey);
      addTearDown(h.module.deactivate);
      await tester.pumpWidget(MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: SizedBox()),
      ));
      late Future<ForgeWebworkEditor?> opening;
      await tester.runAsync(() async {
        opening = h.module.openDocument(keePass);
        await Future<void>.delayed(const Duration(milliseconds: 500));
      });
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('tom-key-passphrase')), _passphrase);
      await tester.tap(find.byKey(const Key('tom-key-confirm')));
      await tester.pumpAndSettle();
      expect(await tester.runAsync(() => opening), isNull);
      final inventory = (await tester.runAsync(h.module.keys.inventory))!;
      // The prompt remembers by default, so the key was persisted on entry;
      // the decline takes it out of the store and the session alike.
      expect(inventory.overriddenLocators, isNot(contains(keePass)));
      expect(h.module.keys.provider.hasOverrideFor(keePass), isFalse);
      expect(_notices(h.shell).single.severity, NotificationSeverity.warning);
    });
  });
}
