// webwork 05d_woneb16 — the root sets the reader's time zone beside its text
// install, before its first widget, so a time a text formats reads in the
// device's zone (Tom Core's tomSetReaderTimeZone; its tests are Tom Core's,
// tom_webwork_ui's woneb16_reader_time_zone_test.dart and tom_webwork_app's).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('WONEB16-R1: main sets the reader\'s zone beside the text install', () {
    final main = File('lib/main.dart').readAsStringSync();
    final install = main.indexOf('webworkInstallTextResources(');
    final zone = main.indexOf('tomSetReaderTimeZone();');
    final run = main.indexOf('runApp(');
    expect(install, isNonNegative);
    expect(zone, greaterThan(install));
    expect(run, greaterThan(zone), reason: 'before the first widget');
  });
}
