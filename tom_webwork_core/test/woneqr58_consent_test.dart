/// woneqr58 (6) — §6.7 / D35 §5.2: no token, no settings value and no
/// non-`local-agent` origin produces an invocation that may run scripts.
///
/// WONEPRPD138-1…4 show that the record is built safe: `mint` cannot set the
/// flag, `withScriptExecution` wants the §5.4 statement verbatim, and the
/// origin enum has one value. §8's item is the other direction — that nothing
/// *arriving* can get there — so this file feeds the record every input the
/// three named sources can produce and checks what comes out:
///
/// * **settings** — every layer that stores scripting or agent data refuses a
///   fragment carrying the flag, at any depth, and every fragment it accepts
///   mints an invocation without it;
/// * **tokens** — a credential's secret is no proof of consent, and neither
///   factory takes a credential, an origin or a flag at all;
/// * **origins** — every remote spelling D35 names is refused.
///
/// The call-site half (`withScriptExecution` is called from the grant dialog
/// only) is the D35-5.2 seam, `auditScriptConsent` — WONEQR58-6a/-6b.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

import '../tool/package_seams.dart'
    show consentHome, resolveWebworkRoot, stripDartComments;

void main() {
  final webworkRoot = resolveWebworkRoot(Directory.current.path);

  group('WONEQR58-6 §6.7 — nothing arriving grants script execution', () {
    test('WONEQR58-6c: no settings value carries the flag — every layer '
        'refuses it, at every depth', () {
      final refusals = <String, void Function()>{
        'agentTools, top level': () =>
            WebworkAgentToolSettings.decode('allowScriptExecution: true\n'),
        'agentTools.defaultScope': () => WebworkAgentToolSettings.decode(
          'defaultScope:\n  allowScriptExecution: true\n',
        ),
        'scripting settings, top level': () =>
            ScriptingPermissionSet.decode('allowScriptExecution: true\n'),
        'scripting settings, in a profile': () => ScriptingPermissionSet.decode(
          'agent:\n  allowScriptExecution: true\n',
        ),
        'document preferences.scripting': () => WebworkPreferences.fromMap({
          'scripting': {
            'full': {'allowScriptExecution': true},
          },
        }),
      };
      for (final entry in refusals.entries) {
        expect(
          entry.value,
          throwsA(isA<WebworkFormatException>()),
          reason: entry.key,
        );
      }
    });

    test('WONEQR58-6d: the settings container hands the refusal on — a '
        'fragment written behind the decoder is not read as a grant', () async {
      final settings = TomKdbxSettingsStore.create(
        KdbxFormat(),
        Credentials(ProtectedValue.fromString('settings-pw')),
        namespace: webworkSettingsNamespace,
      );
      settings.writeFragment(
        WebworkAgentToolSettings.groupName,
        'allowScriptExecution: true\n',
      );
      expect(
        () => settings.agentToolSettings,
        throwsA(isA<WebworkFormatException>()),
      );
      settings.writeFragment(
        ScriptingPermissionSet.groupName,
        'allowScriptExecution: true\n',
      );
      expect(
        () => settings.scriptingSettings,
        throwsA(isA<WebworkFormatException>()),
      );
    });

    test('WONEQR58-6e: every settings value that is accepted mints an '
        'invocation without the flag', () {
      final accepted = [
        WebworkAgentToolSettings.defaults,
        WebworkAgentToolSettings.decode('enabled: false\n'),
        WebworkAgentToolSettings.decode('defaultScope:\n  allowWrite: false\n'),
        WebworkAgentToolSettings.decode(
          'scriptStepBudget: 1\nscriptTimeBudgetMs: 1\n',
        ),
        const WebworkAgentToolSettings(
          scriptStepBudget: 1 << 30,
          scriptTimeBudget: Duration(days: 1),
        ),
      ];
      for (final settings in accepted) {
        for (final scope in [null, WebworkScope(allowWrite: true)]) {
          final invocation = WebworkAgentInvocation.mint(
            settings: settings,
            scope: scope,
          );
          expect(
            invocation.allowScriptExecution,
            isFalse,
            reason: settings.encode(),
          );
          expect(invocation.origin, WebworkAgentOrigin.localAgent);
        }
      }
    });

    test('WONEQR58-6f: a token is no proof of consent', () {
      const tokens = [
        TomToken(host: 'github.com', secret: 'ghp_0123456789abcdef'),
        TomToken(host: 'api.anthropic.com', secret: 'sk-ant-xyz'),
        TomToken(host: 'mcp.example', secret: 'allowScriptExecution'),
        TomToken(host: 'rest.example', secret: 'true'),
      ];
      for (final token in tokens) {
        expect(
          () => WebworkAgentInvocation.withScriptExecution(
            residualRiskShown: token.secret,
          ),
          throwsArgumentError,
          reason: token.host,
        );
      }
    });

    test('WONEQR58-6g: neither factory takes a credential, an origin or the '
        'flag, and the only constructor that sets them is private', () {
      final source = stripDartComments(
        File(p.join(webworkRoot, consentHome)).readAsStringSync(),
      );
      final factories =
          RegExp(r'factory\s+WebworkAgentInvocation\.(\w+)\s*\(\{([^}]*)\}\)')
              .allMatches(source)
              .map((m) => (name: m.group(1)!, params: m.group(2)!))
              .toList();
      expect(factories.map((f) => f.name), ['mint', 'withScriptExecution']);
      for (final factory in factories) {
        expect(
          factory.params,
          isNot(
            contains(
              RegExp(
                r'Token|origin|Origin|allowScriptExecution|secret|credential',
                caseSensitive: false,
              ),
            ),
          ),
          reason: factory.name,
        );
      }
      // Every other way to build one is the private constructor.
      expect(
        RegExp(
          r'^\s*(?:const\s+)?WebworkAgentInvocation\s*\(',
          multiLine: true,
        ).hasMatch(source),
        isFalse,
        reason: 'no public unnamed constructor',
      );
      expect(source, contains('const WebworkAgentInvocation._({'));
    });

    test('WONEQR58-6h: no remote origin is constructible', () {
      for (final wire in [
        'rest',
        'mcp-remote',
        'mcp',
        'network',
        'remote-agent',
        'token',
        ' local-agent',
      ]) {
        expect(
          () => WebworkAgentOrigin.parse(wire),
          throwsArgumentError,
          reason: wire,
        );
      }
      expect(WebworkAgentOrigin.values, [WebworkAgentOrigin.localAgent]);
    });
  });
}
