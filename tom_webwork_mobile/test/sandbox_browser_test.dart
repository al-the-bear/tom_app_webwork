/// 10_woneb1 — the chooser of the app's documents folder (D3 §5, phone and
/// tablet): local documents live in the app's own folder, chosen in the app.
///
/// - SB-1: a document pick lists folders first, then document files; a folder
///   is entered, a document file or a `.webwork` folder bundle is picked;
/// - SB-2: a folder pick creates a folder and chooses the one shown;
/// - SB-3: a save pick answers the folder shown and the name typed;
/// - SB-4: nothing above the app's folder is reached, and a start outside it
///   starts at it;
/// - SB-5: graded none, *New folder* is left out; graded disabled, *Save*
///   is shown and does nothing;
/// - SB-6: the host's files: no executables, no print pipeline, opening in
///   another app is refused with the app's sentence, and a copy with
///   formatting places the plain text.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart'
    show TomAuthState;
import 'package:tom_host_ui/tom_host_ui.dart' show TomClipboardPlacement;
import 'package:tom_resource_testing/tom_resource_testing.dart';
import 'package:tom_webwork_mobile/src/sandbox_files.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

Directory _scratch() {
  var dir = Directory.current;
  while (!Directory('${dir.path}/ztmp').existsSync()) {
    final parent = dir.parent;
    if (parent.path == dir.path) {
      fail('no ztmp above ${Directory.current.path}');
    }
    dir = parent;
  }
  return (Directory(
    '${dir.path}/ztmp/webwork_10_woneb1_sandbox',
  )..createSync(recursive: true)).createTempSync('root-');
}

/// A documents folder with a sub-folder, a document file, a folder bundle
/// and a file that is no document.
Directory _root() {
  final root = _scratch();
  addTearDown(() => root.deleteSync(recursive: true));
  Directory('${root.path}/Projects').createSync();
  File('${root.path}/Projects/plan.webwork.zip').writeAsStringSync('zip');
  File('${root.path}/notes.webwork.kdbx').writeAsStringSync('kdbx');
  Directory('${root.path}/Journal.webwork').createSync();
  File('${root.path}/photo.png').writeAsStringSync('png');
  Directory('${root.path}/.hidden').createSync();
  return root;
}

/// Pumps a page whose button opens the chooser; the answer lands in the
/// returned record once the dialog closes.
Future<({String? Function() answer})> _open(
  WidgetTester tester,
  Directory root,
  WebworkSandboxPick pick, {
  String? start,
  String? suggestedName,
}) async {
  String? answer;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => answer = await showWebworkSandboxBrowser(
              context,
              root: root.path,
              pick: pick,
              initialDirectory: start,
              suggestedName: suggestedName,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return (answer: () => answer);
}

Finder _entry(String name) => find.byKey(Key('webwork-sandbox-entry-$name'));

void main() {
  testWidgets('SB-1: folders first, then documents; a folder is entered, a '
      'document or a bundle is picked [1228]', (tester) async {
    final root = _root();
    final pick = await _open(tester, root, WebworkSandboxPick.document);
    expect(find.text('Open a document'), findsOneWidget);
    expect(find.text('Webwork'), findsOneWidget, reason: 'the root folder');
    final names = tester
        .widgetList<ListTile>(find.byType(ListTile))
        .map((t) => (t.title! as Text).data)
        .toList();
    expect(names, ['Journal.webwork', 'Projects', 'notes.webwork.kdbx']);
    expect(_entry('photo.png'), findsNothing, reason: 'no document');
    expect(_entry('.hidden'), findsNothing);

    await tester.tap(_entry('Projects'));
    await tester.pumpAndSettle();
    expect(find.text('Projects'), findsOneWidget, reason: 'the path shown');
    await tester.tap(_entry('plan.webwork.zip'));
    await tester.pumpAndSettle();
    expect(pick.answer(), '${root.path}/Projects/plan.webwork.zip');

    final bundle = await _open(tester, root, WebworkSandboxPick.document);
    await tester.tap(_entry('Journal.webwork'));
    await tester.pumpAndSettle();
    expect(bundle.answer(), '${root.path}/Journal.webwork');
  });

  testWidgets('SB-2: a folder is created and the one shown chosen [1228]', (
    tester,
  ) async {
    final root = _root();
    final pick = await _open(tester, root, WebworkSandboxPick.folder);
    expect(find.text('Choose a folder'), findsOneWidget);
    await tester.tap(find.byKey(const Key('webwork-sandbox-new-folder')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('webwork-sandbox-new-folder-name')),
      'Team',
    );
    await tester.tap(find.byKey(const Key('webwork-sandbox-create-folder')));
    await tester.pumpAndSettle();
    expect(Directory('${root.path}/Team').existsSync(), isTrue);
    await tester.tap(_entry('Team'));
    await tester.pumpAndSettle();
    expect(find.text('This folder is empty.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('webwork-sandbox-choose')));
    await tester.pumpAndSettle();
    expect(pick.answer(), '${root.path}/Team');
  });

  testWidgets('SB-3: a save answers the folder and the name typed [1228]', (
    tester,
  ) async {
    final root = _root();
    final pick = await _open(
      tester,
      root,
      WebworkSandboxPick.save,
      start: '${root.path}/Projects',
      suggestedName: 'report.webwork.kdbx',
    );
    expect(find.text("Save in Webwork's folder"), findsOneWidget);
    expect(find.text('report.webwork.kdbx'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('webwork-sandbox-name')),
      'budget.webwork.kdbx',
    );
    await tester.tap(find.byKey(const Key('webwork-sandbox-choose')));
    await tester.pumpAndSettle();
    expect(pick.answer(), '${root.path}/Projects/budget.webwork.kdbx');
  });

  testWidgets('SB-4: nothing above the app\'s folder [1228]', (tester) async {
    final root = _root();
    final pick = await _open(
      tester,
      root,
      WebworkSandboxPick.folder,
      start: Directory.systemTemp.path,
    );
    final up = tester.widget<IconButton>(
      find.descendant(
        of: find.byKey(const Key('webwork-sandbox-up')),
        matching: find.byType(IconButton),
      ),
    );
    expect(up.onPressed, isNull, reason: 'started at the app\'s folder');
    await tester.tap(_entry('Projects'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-sandbox-up')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-sandbox-choose')));
    await tester.pumpAndSettle();
    expect(pick.answer(), root.path);
  });

  testWidgets('SB-5: New folder graded none is left out, Save graded '
      'disabled does nothing [1228]', (tester) async {
    await withAuthGrades(
      {
        'tom_webwork_mobile.sandbox.newFolderIconButton': TomAuthState.none,
        'tom_webwork_mobile.sandbox.saveButton': TomAuthState.disabled,
      },
      () async {
        final root = _root();
        final pick = await _open(
          tester,
          root,
          WebworkSandboxPick.save,
          suggestedName: 'a.webwork.zip',
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('webwork-sandbox-new-folder')),
            matching: find.byType(IconButton),
          ),
          findsNothing,
          reason: 'graded none: nothing is drawn',
        );
        await tester.tap(
          find.byKey(const Key('webwork-sandbox-choose')),
          warnIfMissed: false,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('webwork-sandbox-browser')),
          findsOneWidget,
        );
        expect(pick.answer(), isNull);
      },
    );
  });

  testWidgets('SB-6: the host\'s files on a phone [1228]', (tester) async {
    final files = WebworkSandboxFiles(root: '/r', context: () => null);
    expect(await files.executable(), isNull);
    expect(files.printHtml, isNull);
    expect(
      () => files.openExternally(
        WebworkAttachmentFile(
          name: 'a.pdf',
          mimeType: 'application/pdf',
          bytes: Uint8List(0),
        ),
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('Save as'),
        ),
      ),
    );
    expect(
      await files.openContainerFile(),
      isNull,
      reason: 'no context: nothing is shown',
    );
    final placed = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          placed.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final placement = await files.placeOnClipboard(html: '<b>x</b>', text: 'x');
    expect(placement, TomClipboardPlacement.plainTextOnly);
    expect(placed, ['x']);
  });
}
