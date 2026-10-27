/// wonecmps20 — the CAL-HOME seam: the calendar model and its iCalendar codec
/// live in `tom_calendar_model`, and no Webwork library declares them again.
///
/// Exercised against the real tree, where it holds, and against synthetic
/// trees built to cross it, including the anti-vacuity branch.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_build_base/seams.dart';

import '../tool/package_seams.dart';

void main() {
  final webworkRoot = resolveWebworkRoot(Directory.current.path);
  final workspaceRoot = resolveWorkspaceRoot(webworkRoot);
  final scratch = Directory(p.join(workspaceRoot, 'ztmp', 'wonecmps20'));
  var counter = 0;

  String fixture(Map<String, String> files) {
    final root = p.join(scratch.path, 'seam${counter++}');
    final dir = Directory(root);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    for (final entry in files.entries) {
      final file = File(p.join(root, entry.key));
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(entry.value);
    }
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    return root;
  }

  const home = 'tom_ai/modules/tom_calendar_model/lib/src/model.dart';
  const model =
      'class CalendarAppointment {}\n'
      'class CalendarRecurrenceRule {}\n'
      'class ICalendarCodec {}\n'
      'String calendarDescribeTimes(CalendarAppointment a) => "";\n';

  group('CAL-HOME', () {
    test('WONECMPS20-S1: the real tree holds, and the names are read from '
        'the shared package', () {
      expect(auditCalendarModelHome(webworkRoot, workspaceRoot), isEmpty);
      final names = calendarModelNames(workspaceRoot);
      expect(
        names.types,
        containsAll(['CalendarAppointment', 'CalendarTask', 'ICalendarCodec']),
      );
      expect(
        names.functions,
        containsAll(['calendarDescribeTimes', 'calendarDescribeRecurrence']),
      );
    });

    test('WONECMPS20-S2: a copy — bare, Webwork-prefixed, or Webwork in place '
        'of Calendar — and a function copy are reported', () {
      final root = fixture({
        home: model,
        'tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
        'tom_webwork_core/lib/src/a.dart':
            'class WebworkAppointment {}\n'
            'class WebworkICalendarCodec {}\n'
            'String webworkDescribeTimes(Object a) => "";\n',
        'tom_webwork_calendars/pubspec.yaml': 'name: tom_webwork_calendars\n',
        'tom_webwork_calendars/lib/b.dart': 'class CalendarRecurrenceRule {}\n',
      });
      final found = auditCalendarModelHome(root, root);
      expect(found.map((v) => v.seam).toSet(), {'CAL-HOME'});
      final text = found.map((v) => v.message).join('\n');
      expect(text, contains('declares WebworkAppointment'));
      expect(text, contains('declares WebworkICalendarCodec'));
      expect(text, contains('declares webworkDescribeTimes'));
      expect(text, contains('declares CalendarRecurrenceRule'));
      expect(found, hasLength(4));
    });

    test('WONECMPS20-S3: naming the model, calling it, and a type that '
        'delegates to the shared one are the design', () {
      final root = fixture({
        home: model,
        'tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
        'tom_webwork_core/lib/src/a.dart':
            'class WebworkICalendarCodec {\n'
            '  static const _codec = ICalendarCodec();\n'
            '}\n'
            'String line(CalendarAppointment a) =>\n'
            '    calendarDescribeTimes(a);\n',
        'tom_webwork_ui/pubspec.yaml': 'name: tom_webwork_ui\n',
        'tom_webwork_ui/lib/panel.dart':
            'void f(CalendarAppointment a) {\n'
            '  calendarDescribeTimes(a);\n'
            '}\n',
      });
      expect(auditCalendarModelHome(root, root), isEmpty);
    });

    test('WONECMPS20-S4: a tree whose shared package declares no model fails '
        'rather than passing empty', () {
      final root = fixture({
        'tom_ai/modules/tom_calendar_model/lib/x.dart': 'class Unrelated {}\n',
        'tom_webwork_core/pubspec.yaml': 'name: tom_webwork_core\n',
        'tom_webwork_core/lib/a.dart': 'class A {}\n',
      });
      expect(
        auditCalendarModelHome(root, root).single.message,
        contains('prove nothing'),
      );
    });
  });
}
