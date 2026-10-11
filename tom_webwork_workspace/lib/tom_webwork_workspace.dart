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
        WebworkFileTabView,
        webworkDecodeText,
        webworkNoEditorSentence,
        webworkReadOnlyAbove,
        webworkRefuseAbove;
export 'src/file_tree.dart';
export 'src/filter.dart';
export 'src/glob.dart';
export 'src/workspace_browser.dart';
export 'src/workspace_host.dart';
export 'src/workspace_settings.dart';
