/// Docking a run started from the shell in its session's trail tab.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../shell/app_state.dart';
import '../shell/notices.dart';
import '../shell/phone_shell.dart';
import 'trail/docked_run.dart';
import 'trail/trail_view.dart';

/// Docks [run] in its session's tab and shows it: the docked panel opens on
/// the desktop, the trail sheet on the phone. Answers whether it was docked.
///
/// Refused when the session already has a run (D13 §12.1): the notice says
/// so and names the way out, and [run] is disposed unstarted.
bool webworkDockAiRun(
  BuildContext context,
  WebworkAppState app,
  WebworkDockedAiRun run,
) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final phone = context.findAncestorWidgetOfExactType<WebworkPhoneShell>() !=
      null;
  try {
    app.aiTrail.dock(run);
  } on WebworkAiSessionException catch (e) {
    run.dispose();
    webworkShowNotice(messenger, kind: 'ai-session', message: e.message);
    return false;
  }
  if (phone) unawaited(showWebworkAiTrailSheet(context, app.aiTrail));
  return true;
}
