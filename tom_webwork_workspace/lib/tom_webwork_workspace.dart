/// Webwork's Workspace browser (D36): registered local folders, the
/// file-tree port, filters and presets, and the Workspace area of the shell.
///
/// A composition root with a local file system builds a
/// [WebworkWorkspaceBrowser] over the device settings and calls
/// [registerWebworkWorkspace]; the shell then shows the Workspace area.
library;

export 'src/area/filter_editor.dart'
    show showWebworkFilterEditor, showWebworkPresetManager;
export 'src/area/workspace_area.dart'
    show WebworkWorkspaceArea, webworkIsQuestShaped, webworkQuestViewId;
export 'src/file_tab_view.dart'
    show
        WebworkFileSessionScope,
        WebworkFileTabView,
        webworkLineDiff,
        webworkNoEditorSentence;
export 'src/env/env_file.dart';
export 'src/env/env_file_editor.dart';
export 'src/file_tree.dart';
export 'src/filter.dart';
export 'src/glob.dart';
export 'src/markdown/markdown_file_editor.dart';
export 'src/markdown/markdown_outline.dart';
export 'src/markdown/markdown_render.dart';
export 'src/quest/quest_files.dart';
export 'src/quest/quest_view.dart';
export 'src/text/file_session.dart';
export 'src/text/schema_cache.dart';
export 'src/text/text_codec.dart';
export 'src/text/text_file_editor.dart';
export 'src/text/text_source.dart';
export 'src/todo_file/decisions_journal.dart';
export 'src/todo_file/todo_aggregate.dart';
export 'src/todo_file/todo_file.dart';
export 'src/todo_file/todo_file_board.dart';
export 'src/todo_file/todo_file_controller.dart';
export 'src/todo_file/todo_file_editor.dart';
export 'src/todo_file/todo_ids.dart';
export 'src/todo_file/todo_relocation.dart';
export 'src/todo_file/todo_transfer_file.dart';
export 'src/todo_file/todo_validation.dart';
export 'src/todo_file/yaml_emit.dart';
export 'src/workspace_browser.dart';
export 'src/yaml/yaml_file_editor.dart';
export 'src/yaml/yaml_highlight.dart';
export 'src/workspace_host.dart';
export 'src/workspace_settings.dart';
