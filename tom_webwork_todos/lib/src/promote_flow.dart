/// The D8 §3.4 "promote to section" gesture — one flow, two surfaces.
///
/// The §4 checklist row and the §7.2 board overlay both offer it, and both go
/// through here rather than each running the D5 §2 operation themselves: the
/// target choice, the refusal wording and the confirmation are the same
/// decision wherever the gesture is made, and two copies would be two answers
/// to what "promote" means.
library;

import 'package:flutter/material.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:uuid/uuid.dart';

/// The label the picker shows for [target].
///
/// Public because a test that asserts the choice is on screen must name it the
/// way the dialog does.
String webworkTodoExtractionTargetLabel(WebworkTodoExtractionTarget target) =>
    switch (target) {
      WebworkTodoExtractionTarget.todo => 'Todo section (keeps every facet)',
      WebworkTodoExtractionTarget.text => 'Text section (checkbox blocks)',
      WebworkTodoExtractionTarget.calendar =>
        'Calendar section (needs a due date)',
    };

/// Runs the gesture against [host]: pick a target, promote, report a refusal.
///
/// Returns the new section, or null when the user cancelled or the promotion
/// was refused. [onChanged] fires only on success, so a cancelled pick does not
/// dirty the document.
Future<WebworkSection?> runWebworkPromoteTodoItems(
  BuildContext context, {
  required WebworkSection host,
  required List<String> itemIds,
  VoidCallback? onChanged,
  String Function()? newSectionId,
}) async {
  final target = await showWebworkPromoteTargetDialog(context);
  if (target == null || !context.mounted) return null;

  try {
    final result = webworkPromoteTodoItems(
      host: host,
      itemIds: itemIds,
      newSectionId: newSectionId?.call() ?? const Uuid().v4(),
      target: target,
    );
    onChanged?.call();
    // The rule every section-creating action follows (woneprpd107, D4 §6.1):
    // the view stays on the list, and the notice names the new section with
    // an Open action. Silence here left the items simply gone from the list.
    if (context.mounted) {
      final n = itemIds.length;
      final message = 'Moved $n item${n == 1 ? '' : 's'} to '
          '${webworkQuotedHeadline(result.section)}.';
      // With a host the notice offers to open the new section; without one
      // the sentence is still said.
      final host = WebworkSectionEditorHost.maybeOf(context);
      if (host != null) {
        host.sectionCreated(context, result.section, message: message);
      } else {
        tomShowNotice(
          ScaffoldMessenger.maybeOf(context),
          kind: 'created-section',
          message: message,
          key: const Key('webwork-created-section-notice'),
        );
      }
    }
    return result.section;
  } on WebworkExtractionRefused catch (refusal) {
    if (!context.mounted) return null;
    // A refusal is a sentence, not a silent no-op: D5 §2 requires the reason to
    // be named, and the reason here names the items to fix.
    tomShowNotice(
      ScaffoldMessenger.maybeOf(context),
      kind: 'promote-refused',
      textKey: const Key('webwork-promote-refused'),
      message: refusal.reason,
    );
    return null;
  }
}

/// Asks which type the promoted section should be (the D5 §2 matrix row).
///
/// A dialog rather than a submenu, because the choice carries consequences the
/// row menu has no room to state — `calendar` refuses undated items, and `text`
/// stops the items being todos at all.
Future<WebworkTodoExtractionTarget?> showWebworkPromoteTargetDialog(
  BuildContext context,
) {
  return showDialog<WebworkTodoExtractionTarget>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('webwork-promote-target'),
      title: const Text('Promote to section'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final target in WebworkTodoExtractionTarget.values)
              ListTile(
                key: Key('webwork-promote-target-${target.name}'),
                dense: true,
                title: Text(webworkTodoExtractionTargetLabel(target)),
                onTap: () => Navigator.pop(context, target),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('webwork-promote-cancel'),
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    ),
  );
}
