/// woneqr36 items 5 and 7.
///
/// Item 5 — D3 §6: the auto-clear delay `clipboardClearSeconds` (default
/// 30 s) is a roaming preference. The service that clears is `tom_basics`'
/// `TomProtectedClipboard`, whose own suite holds its behaviour.
///
/// Item 7 — D3 §1.1: the device and user scopes hold disjoint keys by design,
/// so no layered resolver exists for keys that never collide. Read from the
/// sources, so a key added to either scope is checked without editing this
/// test.
library;

import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

void main() {
  group('WONEQR36 the clipboard auto-clear delay', () {
    test(
        'WONEQR36-B18: clipboardClearSeconds round-trips through the '
        'preferences fragment, is omitted at its default, and refuses a '
        'clear that would never run [1002]', () {
      expect(WebworkRoamingPreferences.defaults.encode(), isEmpty);
      final ten = WebworkRoamingPreferences.defaults
          .copyWith(clipboardClearSeconds: 10);
      expect(ten.encode(), contains('clipboardClearSeconds: 10'));
      expect(WebworkRoamingPreferences.decode(ten.encode()), ten);
      expect(WebworkRoamingPreferences.decode(ten.encode())
          .clipboardClearAfter, const Duration(seconds: 10));
      for (final bad in ['0', '-5', '2.5', '"30"']) {
        expect(
          () => WebworkRoamingPreferences.decode('clipboardClearSeconds: $bad'),
          throwsA(isA<WebworkFormatException>()),
          reason: bad,
        );
      }
    });
  });

  test(
      'WONEQR36-B19: D3 §1.1 — no key appears in both the device scope and '
      'the user scope (group names and fragment keys) [1002]', () async {
    final src = Directory(p.join('lib', 'src'));
    // The device file and the identity and location groups are
    // tom_core_settings'; its sources are found where the package resolves.
    final settingsLib = File.fromUri((await Isolate.resolvePackageUri(
      Uri.parse('package:tom_core_settings/tom_core_settings.dart'),
    ))!)
        .parent;
    final settingsSrc = Directory(p.join(settingsLib.path, 'src'));
    final constant = RegExp(r"static const (\w+) =\s*'([A-Za-z][\w.-]*)';");

    final device = <String>{
      for (final file in [
        File(p.join(src.path, 'settings', 'device_settings.dart')),
        File(p.join(settingsSrc.path, 'device_settings.dart')),
      ])
        for (final match in constant.allMatches(file.readAsStringSync()))
          if (match.group(1)!.endsWith('Key')) match.group(2)!,
    };
    expect(device, containsAll([
      TomDeviceSettings.settingsKeyHandleKey,
      TomDeviceSettings.diagnosticsLogPathKey,
      TomDeviceSettings.cacheQuotaBytesKey,
      WebworkDeviceKeys.formulaBackendKey,
    ]));

    // Every file that names a D3 §1.2 group contributes its group name and
    // every string constant beside it — an over-approximation of the keys its
    // fragment can hold, which only makes the check stricter.
    final user = <String>{};
    final groupFiles = <String>[];
    for (final file in [
      ...src.listSync(recursive: true).whereType<File>(),
      ...settingsSrc.listSync(recursive: true).whereType<File>(),
    ]) {
      if (!file.path.endsWith('.dart')) continue;
      final source = file.readAsStringSync();
      if (!source.contains('static const groupName')) continue;
      groupFiles.add(file.path);
      for (final match in constant.allMatches(source)) {
        user.add(match.group(2)!);
      }
    }
    expect(groupFiles, isNotEmpty);
    expect(user, containsAll([
      WebworkRoamingPreferences.groupName,
      WebworkSyncSettings.groupName,
      TomStorageLocation.groupName,
      'clipboardClearSeconds',
    ]));

    expect(device.intersection(user), isEmpty,
        reason: 'D3 §1.1: the scopes hold disjoint keys, so precedence '
            'between them never has to be resolved');
  });
}
