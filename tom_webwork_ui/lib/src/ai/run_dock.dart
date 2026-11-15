/// Docking a run started from the shell in its session's trail tab.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_llm/tom_llm.dart';
import 'package:tom_ai_trail_ui/tom_ai_trail_ui.dart';
import 'package:tom_ui_support/tom_ui_support.dart';

import '../shell/app_state.dart';
import '../shell/phone_shell.dart';

/// Docks [run] in its session's tab and shows it: the docked panel opens on
/// the desktop, the trail sheet on the phone. Answers whether it was docked.
///
/// Refused when the session already has a run (D13 §12.1): the notice says
/// so and names the way out, and [run] is disposed unstarted.
bool webworkDockAiRun(
  BuildContext context,
  WebworkAppState app,
  TomDockedAiRun run,
) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final phone = context.findAncestorWidgetOfExactType<WebworkPhoneShell>() !=
      null;
  try {
    app.aiTrail.dock(run);
  } on LlmSessionException catch (e) {
    run.dispose();
    tomShowNotice(messenger, kind: 'ai-session', message: e.message);
    return false;
  }
  if (phone) unawaited(showTomAiTrailSheet(context, app.aiTrail));
  return true;
}
