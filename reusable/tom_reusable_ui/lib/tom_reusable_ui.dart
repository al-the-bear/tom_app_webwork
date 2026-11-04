/// Reusable UI and host capabilities for Tom applications — the portable part.
///
/// Imports no `dart:io` and no `package:web`, so every platform can take it:
/// the clipboard placement result and the place/print function shapes, the
/// protected-value clipboard binding over Flutter's own clipboard, the key,
/// token and sign-in prompts, the
/// three-way merge view, the sync status presentation and indicator, and the
/// byte-preserving file editors — text, `.env`, YAML and Markdown — over a
/// host the application implements (`TomFileEditorHost`).
///
/// Platform halves have entry points of their own:
/// `package:tom_reusable_ui/desktop.dart` (the two-flavour clipboard, the
/// concealed protected-value binding, printing through the OS) and
/// `package:tom_reusable_ui/web.dart` (the browser clipboard and print
/// dialog).
library;

export 'src/clipboard/clipboard_placement.dart';
export 'src/clipboard/flutter_clipboard_port.dart';
export 'src/print/print_html.dart';
export 'src/credentials/key_dialog.dart';
export 'src/credentials/key_fields.dart';
export 'src/credentials/sign_in.dart';
export 'src/credentials/sign_in_indicator.dart';
export 'src/credentials/token_dialog.dart';
export 'src/credentials/token_keeper.dart';
export 'src/merge_view/merge_model.dart';
export 'src/merge_view/merge_renderers.dart';
export 'src/merge_view/merge_view.dart';
export 'src/sync_status/sync_indicator.dart';
export 'src/sync_status/sync_presentation.dart';
export 'src/after_build.dart';
export 'src/calendar/appointment_editor.dart';
export 'src/calendar/date_time_fields.dart';
export 'src/calendar/recurrence_field.dart';
export 'src/colour/readable_colour.dart';
export 'src/editing/editing_surface.dart';
export 'src/notices/notices.dart';
export 'src/todo/todo_badges.dart';
export 'src/todo/todo_details.dart'
    show TomTodoCandidate, showTomTodoDetails, tomCopyTodoDetails;
export 'src/todo/todo_row.dart';
export 'src/todo_file/todo_aggregate.dart';
export 'src/todo_file/todo_file_controller.dart';
export 'src/todo_file/todo_file_editor.dart';
export 'src/todo_file/todo_relocation.dart';
export 'src/todo_file/todo_validation.dart';
export 'src/trail/docked_run.dart';
export 'src/trail/session_picker.dart';
export 'src/trail/trail_controller.dart';
export 'src/trail/trail_markdown.dart';
export 'src/trail/trail_view.dart';
export 'src/file_editor/file_editor_host.dart';
export 'src/file_editor/schema_cache.dart';
export 'src/file_editor/session_listenable.dart';
export 'src/file_editor/text_source.dart';
export 'src/text_editor/text_file_editor.dart';
export 'src/env_editor/env_file_editor.dart';
export 'src/yaml_editor/yaml_file_editor.dart';
export 'src/yaml_editor/yaml_highlight.dart';
export 'src/markdown_editor/markdown_file_editor.dart';
export 'src/markdown_editor/markdown_highlight.dart';
export 'src/markdown_editor/markdown_outline.dart';
export 'src/markdown_editor/markdown_render.dart';
