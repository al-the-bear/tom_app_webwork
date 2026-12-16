// The root starts with words, not ids, and grades through the installed
// adapter (webwork 05d_woneb2; the workspace guidelines i18n.md section 8 and
// ui_authorization.md section 7). flutter_test_config.dart installs the
// assembled files, as lib/main.dart does before the first widget.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart'
    show TomAuthState, TomAuthorization;
import 'package:tom_flutter_ui/tom_flutter_ui.dart'
    show TomAuthorizationScope, TomFilledButton;
import 'package:tom_webwork_web/main.dart';
import 'package:tom_webwork_web/src/texts.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _authAsset = 'assets/resources/tom_webwork_web_auth.json';

/// A text that is an unresolved id: what a Tom widget shows when its text
/// is missing (`tom_webwork_ui.attachment.saveAsButton.label`).
final _idShape = RegExp(r'^[a-z][a-z0-9_]*(\.[A-Za-z0-9_]+){2,}$');

/// An asset bundle answering one asset from memory.
class _OneAsset extends CachingAssetBundle {
  _OneAsset(this.path, this.text);

  final String path;
  final String text;

  @override
  Future<ByteData> load(String key) async {
    if (key != path) throw StateError('no asset $key');
    return ByteData.sublistView(Uint8List.fromList(utf8.encode(text)));
  }
}

void main() {
  tearDown(TomAuthorization.reset);

  testWidgets('WTG-1: the shell starts with words, not ids', (tester) async {
    await tester.pumpWidget(
      WebworkWebApp(
        auditLog: AgentMemoryAuditLog(),
        scriptEditor: (editor: null, unavailableReason: 'not in this test'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(WebworkResourcesScope), findsOneWidget);
    expect(find.byType(TomAuthorizationScope), findsOneWidget);
    final shown = [
      for (final widget in tester.widgetList<RichText>(find.byType(RichText)))
        widget.text.toPlainText(),
    ];
    expect(shown, isNotEmpty);
    final ids = shown.where(_idShape.hasMatch).toList();
    expect(ids, isEmpty, reason: 'shown as ids: $ids');
  });

  test('WTG-2: the root\'s own texts are words', () {
    expect(
      webworkWebTexts().text('files.saveAsTitleText.label'),
      'Save as on GitHub',
    );
    expect(
      webworkWebTexts().text(
        'annotations.noBackendMessage.text',
        params: {'folder': 'github:a/b'},
      ),
      'no storage backend in the browser build can reach github:a/b',
    );
  });

  testWidgets(
    'WTG-3: an element graded none through the installed adapter is gone',
    (tester) async {
      // The installed catalogue, with the one policy entry the test adds.
      final catalogue =
          jsonDecode(File(_authAsset).readAsStringSync())
              as Map<String, dynamic>;
      const element = 'tom_webwork_web.icsPaste.importButton';
      expect(TomAuthorization.resolveAuth(element), TomAuthState.full);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: WebworkResourcesScope(
            child: Builder(
              builder: (context) => webworkInPackageScope(
                webworkWebPackage,
                () => TomFilledButton(
                  tomId: 'icsPaste.importButton',
                  onPressed: () {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('Import'), findsOneWidget);

      await tester.runAsync(
        () => webworkInstallAuthorization(
          _authAsset,
          bundle: _OneAsset(
            _authAsset,
            jsonEncode({
              ...catalogue,
              'policy': {
                'roles': {
                  '*': {
                    'fallback': 'default',
                    'paths': {element: 'none'},
                  },
                },
              },
            }),
          ),
        ),
      );
      await tester.pump();
      expect(TomAuthorization.resolveAuth(element), TomAuthState.none);
      expect(find.text('Import'), findsNothing);
    },
  );
}
