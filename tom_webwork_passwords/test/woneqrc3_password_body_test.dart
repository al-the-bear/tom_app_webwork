/// woneqrc3 — the D10 read-only password body: the §2.1 field set in the
/// clear with the password masked, a thirty-second reveal that masks itself
/// again (and on dispose), copies that go through the protected clipboard,
/// the open-in-browser affordance, and the §2.2 foreign fields by name with
/// their values withheld.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_passwords/tom_webwork_passwords.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';

const idLogin = 'c3b00000-0000-4000-8000-000000000001';
const idOther = 'c3b00000-0000-4000-8000-000000000002';
const secret = 'hunter2-correct-horse-c3b';
const otherSecret = 'another-secret-c3b';

class FakeClipboard implements TomClipboardPort {
  String? text;
  final placed = <String>[];

  @override
  Future<TomClipboardReceipt?> placeConcealed(String value) async {
    placed.add(value);
    text = value;
    return TomClipboardReceipt(value);
  }

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async {
    if (text != receipt.text) return false;
    text = null;
    return true;
  }
}

WebworkSection login({
  String id = idLogin,
  String password = secret,
  List<WebworkForeignField> foreign = const [],
  int attachments = 0,
  String? url = 'https://bank.example/login',
}) =>
    WebworkSection(
      id: id,
      headline: 'Bank',
      type: WebworkSectionType.password,
      content: WebworkPasswordFields(
        username: 'ada',
        password: TomProtectedValue.of(password),
        url: url,
        notes: 'line one\nline two',
        foreignFields: foreign,
        attachmentCount: attachments,
      ).toContent(),
    );

Widget host(
  WebworkSection section, {
  TomProtectedClipboard? clipboard,
  WebworkUrlOpener? openUrl,
  Duration revealFor = const Duration(seconds: 30),
}) {
  final document = WebworkDocument.of(rootId: section.id, sections: [section]);
  return MaterialApp(
    home: Scaffold(
      body: WebworkPasswordSectionBody(
        key: ValueKey(section.id),
        data: WebworkContentViewContext(
          scope: WebworkRenderScope(
            document: document,
            registry: WebworkContentViewRegistry(),
            resolver: (ref) => document.sections[ref.sectionId],
          ),
          section: section,
          ancestors: {section.id},
          readOnly: true,
        ),
        clipboard: clipboard,
        openUrl: openUrl,
        revealFor: revealFor,
      ),
    ),
  );
}

/// Every text the tree shows, so a leak is found wherever it is drawn.
String allText(WidgetTester tester) => [
      for (final w in tester.widgetList<Text>(find.byType(Text)))
        w.data ?? w.textSpan?.toPlainText() ?? '',
      for (final w
          in tester.widgetList<SelectableText>(find.byType(SelectableText)))
        w.data ?? w.textSpan?.toPlainText() ?? '',
    ].join('\n');

void main() {
  testWidgets('WONEQRC3-B1: the §2.1 fields are in the clear, the password '
      'masked, and nothing is editable [1006]', (tester) async {
    await tester.pumpWidget(host(login()));
    expect(find.byKey(const Key('webwork-password-username')), findsOneWidget);
    expect(find.text('ada'), findsOneWidget);
    expect(find.text('https://bank.example/login'), findsOneWidget);
    expect(find.text('line one\nline two'), findsOneWidget);
    expect(find.text(TomProtectedValue.mask), findsOneWidget);
    expect(allText(tester), isNot(contains(secret)));
    expect(find.byType(TextField), findsNothing,
        reason: 'read-only in wave 1: no field is editable');
    expect(find.byKey(const Key('webwork-password-read-only')), findsOneWidget);
    // Marked as a password surface for a host (D12 §3.1).
    expect(
      tester
          .widget<TomEditingSurface>(find.byType(TomEditingSurface))
          .kind,
      TomEditingSurfaceKind.password,
    );
  });

  testWidgets('WONEQRC3-B2: reveal shows the secret with a countdown and '
      'masks again after thirty seconds [1006]', (tester) async {
    await tester.pumpWidget(host(login()));
    await tester.tap(find.byKey(const Key('webwork-password-reveal')));
    await tester.pump();
    expect(find.text(secret), findsOneWidget);
    expect(find.byKey(const Key('webwork-password-reveal-countdown')),
        findsOneWidget);
    expect(find.text('Hides in 30 s'), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Hides in 29 s'), findsOneWidget);
    await tester.pump(const Duration(seconds: 28));
    expect(find.text('Hides in 1 s'), findsOneWidget);
    expect(find.text(secret), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(secret), findsNothing);
    expect(find.text(TomProtectedValue.mask), findsOneWidget);
    expect(find.byKey(const Key('webwork-password-reveal-countdown')),
        findsNothing);
    expect(allText(tester), isNot(contains(secret)));
  });

  testWidgets('WONEQRC3-B3: the reveal toggle hides on request, and a '
      'replaced section masks [1006]', (tester) async {
    await tester.pumpWidget(host(login()));
    await tester.tap(find.byKey(const Key('webwork-password-reveal')));
    await tester.pump();
    expect(find.text(secret), findsOneWidget);
    await tester.tap(find.byKey(const Key('webwork-password-reveal')));
    await tester.pump();
    expect(find.text(secret), findsNothing);

    // Revealed, then the body is handed another section: masked.
    await tester.tap(find.byKey(const Key('webwork-password-reveal')));
    await tester.pump();
    expect(find.text(secret), findsOneWidget);
    await tester.pumpWidget(host(login(id: idOther, password: otherSecret)));
    await tester.pump();
    expect(find.text(secret), findsNothing);
    expect(find.text(otherSecret), findsNothing);
    expect(find.text(TomProtectedValue.mask), findsOneWidget);
  });

  testWidgets('WONEQRC3-B4: disposing the body while revealed leaves no '
      'timer and no text behind [1006]', (tester) async {
    await tester.pumpWidget(host(login()));
    await tester.tap(find.byKey(const Key('webwork-password-reveal')));
    await tester.pump();
    expect(find.text(secret), findsOneWidget);
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    expect(find.text(secret), findsNothing);
    // A periodic timer left running would fail the test as a pending timer.
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('WONEQRC3-B5: copies of UserName, Password and URL all go '
      'through the protected clipboard and clear themselves [1006]',
      (tester) async {
    final port = FakeClipboard();
    final clipboard = TomProtectedClipboard(
      port: port,
      clearAfter: () => const Duration(seconds: 30),
    );
    addTearDown(clipboard.dispose);
    await tester.pumpWidget(host(login(), clipboard: clipboard));

    await tester.tap(find.byKey(const Key('webwork-password-copy-username')));
    await tester.pump();
    expect(port.text, 'ada');
    expect(clipboard.isArmed, isTrue);

    await tester.tap(find.byKey(const Key('webwork-password-copy-password')));
    await tester.pump();
    expect(port.text, secret, reason: 'through revealPassword(), to the port');
    expect(find.text(secret), findsNothing,
        reason: 'copying does not reveal');
    expect(allText(tester), isNot(contains(secret)));

    await tester.tap(find.byKey(const Key('webwork-password-copy-url')));
    await tester.pump();
    expect(port.text, 'https://bank.example/login');
    expect(port.placed, ['ada', secret, 'https://bank.example/login']);

    await tester.pump(const Duration(seconds: 30));
    expect(port.text, isNull, reason: 'the D3 §6 auto-clear ran');
    expect(clipboard.isArmed, isFalse);
  });

  testWidgets('WONEQRC3-B6: without a clipboard there are no copy buttons; '
      'the URL affordance opens the field\'s value [1006]', (tester) async {
    final opened = <Uri>[];
    await tester.pumpWidget(host(login(), openUrl: (url) async {
      opened.add(url);
      return true;
    }));
    expect(find.byKey(const Key('webwork-password-copy-username')),
        findsNothing);
    expect(find.byKey(const Key('webwork-password-copy-password')),
        findsNothing);
    expect(find.byKey(const Key('webwork-password-copy-url')), findsNothing);
    expect(find.byKey(const Key('webwork-password-url')), findsOneWidget);

    await tester.tap(find.byKey(const Key('webwork-password-open-url')));
    await tester.pump();
    expect(opened, [Uri.parse('https://bank.example/login')]);

    // No URL, no affordance.
    await tester.pumpWidget(host(login(url: null), openUrl: (_) async => true));
    expect(find.byKey(const Key('webwork-password-open-url')), findsNothing);
    expect(find.byKey(const Key('webwork-password-url')), findsOneWidget);
  });

  testWidgets('WONEQRC3-B7: foreign fields are listed by name, protected ones '
      'masked, values withheld, and the footer counts them with the '
      'attachments [1006]', (tester) async {
    await tester.pumpWidget(host(login(
      foreign: const [
        WebworkForeignField('otp', protected: true),
        WebworkForeignField('TOTP Seed', protected: false),
        WebworkForeignField('Custom', protected: false),
      ],
      attachments: 2,
    )));
    expect(find.text('Other fields'), findsOneWidget);
    expect(find.text('otp'), findsOneWidget);
    expect(find.text('TOTP Seed'), findsOneWidget);
    expect(find.text('Custom'), findsOneWidget);
    // The password's mask and the protected foreign field's: two masks.
    expect(find.text(TomProtectedValue.mask), findsNWidgets(2));
    expect(find.byKey(const Key('webwork-password-foreign-otp')), findsOneWidget);
    expect(
      tester
          .widget<SelectableText>(
              find.byKey(const Key('webwork-password-foreign-TOTP Seed')))
          .data,
      '',
      reason: 'a plain foreign value is withheld too — it was never read',
    );
    expect(
      find.text('3 additional fields from another application are preserved; '
          '2 attachments are preserved.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('webwork-password-foreign-footer')),
        findsOneWidget);
  });

  testWidgets('WONEQRC3-B8: no foreign fields, no footer; one of each is '
      'worded singular [1006]', (tester) async {
    await tester.pumpWidget(host(login()));
    expect(find.byKey(const Key('webwork-password-foreign-footer')),
        findsNothing);
    expect(find.text('Other fields'), findsNothing);

    await tester.pumpWidget(host(login(
      foreign: const [WebworkForeignField('otp', protected: true)],
      attachments: 1,
    )));
    expect(
      find.text('1 additional field from another application is preserved; '
          '1 attachment is preserved.'),
      findsOneWidget,
    );
  });

  testWidgets('WONEQRC3-B9: a section whose secret is a String is refused by '
      'the body, naming the section and never the value [1006]',
      (tester) async {
    final broken = WebworkSection(
      id: idLogin,
      headline: 'Bank',
      type: WebworkSectionType.password,
      content: const {'password': secret},
    );
    await tester.pumpWidget(host(broken));
    final error = tester.takeException();
    expect(error, isA<StateError>());
    expect('$error', contains(idLogin));
    expect('$error', isNot(contains(secret)));
  });
}
