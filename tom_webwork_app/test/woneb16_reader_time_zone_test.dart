// webwork 05d_woneb16 — the root sets the reader's time zone beside its text
// install (lib/main.dart, tomSetReaderTimeZone), so a time a text formats
// reads as the device's local time: the sync line's "Last synced" and
// "Paused until", the AI trail's run header. flutter_test_config.dart installs
// the root's assembled texts, as lib/main.dart does.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart'
    show TomResourceContext, TomTexts, tomSetReaderTimeZone;
import 'package:tom_core_storage/tom_core_storage.dart' show TomRateLimitKind;
import 'package:tom_core_sync/tom_core_sync.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

String _two(int n) => n.toString().padLeft(2, '0');

void main() {
  tearDown(() => TomResourceContext.setTimeZone(null));

  final at = DateTime.utc(2026, 7, 15, 14, 20, 5);
  final local = at.toLocal();
  final hm = '${_two(local.hour)}:${_two(local.minute)}';

  test('WONEB16-R1: main sets the reader\'s zone beside the text install', () {
    final main = File('lib/main.dart').readAsStringSync();
    final install = main.indexOf('webworkInstallTextResources(');
    final zone = main.indexOf('tomSetReaderTimeZone();');
    final run = main.indexOf('runApp(');
    expect(install, isNonNegative);
    expect(zone, greaterThan(install));
    expect(run, greaterThan(zone), reason: 'before the first widget');
  });

  test('WONEB16-R2: a sync line shows the device\'s local time', () async {
    await tomSetReaderTimeZone();
    final line = webworkSyncPresentationForDocument(
      TomSyncStatus(
        locator: 'a.webwork',
        state: TomSyncState.clean,
        pendingCount: 0,
        conflicts: const [],
        offline: false,
        lastSyncedAt: at,
        lastError: null,
        rateLimitedUntil: at,
        rateLimitKind: TomRateLimitKind.quota,
      ),
    );
    expect(line.label, 'Paused until $hm');
    expect(line.tooltip, contains('Last synced $hm'));
  });

  test('WONEB16-R3: the AI trail\'s run header shows the device\'s local '
      'time', () async {
    await tomSetReaderTimeZone();
    final header = webworkInPackageScope(
      'tom_ai_trail_ui',
      () => TomTexts(webworkPackageScope('tom_ai_trail_ui')).text(
        'entry.runHeaderText.label',
        params: {'purpose': 'Ask', 'provider': 'Claude', 'model': '', 'at': at},
      ),
    );
    expect(header, endsWith('$hm:${_two(local.second)}'));
  });
}
