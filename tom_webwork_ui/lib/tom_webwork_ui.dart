/// Webwork standalone application shell (D4): the desktop/tablet + phone
/// layout, multi-document workspace, tree/TOC/search navigation, document
/// lifecycle, and the P8 key flow over the `tom_webwork_core` model.
///
/// Content-type body editors are injected through
/// [WebworkContentViewRegistry], so the heavy content packages
/// (`tom_webwork_documents`, `_spreadsheets`, `_calendars`, …) never become
/// hard shell dependencies.
library;

// Controller (workspace state, panes, tabs).
export 'src/controller/workspace_controller.dart';
export 'src/files/file_kind.dart';
export 'src/files/workspace_seam.dart';

// Content-view registry seam, plus the §3.7 scope-aware renderer every content
// type draws embedded sections with. Both dispatch on section type, so both
// belong to the shell rather than to any one member of that type set.
export 'src/content/container_body.dart';
export 'src/shell/readable_colour.dart';
export 'src/content/content_view_registry.dart';
export 'src/content/embed_ref.dart';
export 'src/content/render_scope.dart';
export 'src/content/editing_surface.dart';
export 'src/content/history_commands.dart';
export 'src/content/rich_text_commands.dart';
export 'src/content/section_renderer.dart';
export 'src/content/sheet_shift_flow.dart';

// Navigation: the tree, the Explorer's view state, its moves and bulk
// operations (D4 §6.1), and the breadcrumb's sibling dropdown (§6.2).
export 'src/navigation/breadcrumb.dart';
export 'src/navigation/explorer_bulk_flow.dart';
export 'src/navigation/explorer_controller.dart';
export 'src/navigation/explorer_edits.dart';
export 'src/navigation/tree.dart';

// AI (D13): the shell's gate over the core provider port, and the §5
// integration points as editor actions. The concrete provider lives in
// `tom_webwork_ai`, which the shell may not name (S26) — the composition root
// injects it.
export 'src/ai/agent_grant_dialog.dart';
export 'src/ai/agent_run.dart';
export 'src/ai/audit_viewer.dart';
export 'src/ai/ai_controller.dart';
export 'src/ai/ai_indicator.dart';
export 'src/ai/ai_install_dialog.dart';
export 'src/ai/ai_actions.dart';
export 'src/ai/encrypted_runs.dart';
export 'src/ai/run_dock.dart';
export 'src/ai/trail/docked_run.dart';
export 'src/ai/trail/session_picker.dart';
export 'src/ai/trail/trail_controller.dart';
export 'src/ai/trail/trail_markdown.dart';
export 'src/ai/trail/trail_view.dart';

// Collaboration (D11): the folder-scoped annotation store registry, its status
// surface, the read-only activity panel, and the §8 per-section annotation
// panel with the editor seam its todo and appointment kinds are injected
// through (the D8/D9 editors live in packages the shell may not depend on).
// Plus the §5 backend-switch action: the one surface from which a folder's
// annotation backend can change, and the only place the migration report is
// read before the source is retired.
export 'src/collaboration/annotation_controller.dart';
export 'src/collaboration/annotation_editors.dart';
export 'src/collaboration/annotation_indicator.dart';
export 'src/collaboration/backend_migration_panel.dart';
export 'src/collaboration/backend_prose.dart';
export 'src/collaboration/section_annotation_panel.dart';

// Sync (D28 §8): status surface, aggregate, conflict routing.
export 'src/sync/sync_controller.dart';
export 'src/sync/sync_presentation.dart';
export 'src/sync/sync_indicator.dart';

// The D5 §5 three-way merge view — the single conflict surface every producer
// (save-time merge, sync cycle, status line) routes to.
export 'src/merge/merge_view.dart';

// The D9 §6.2 iCalendar import flow: source → decode → review → apply.
// Export (D5 §7/§8): the print/export dialog and the "copy with formatting"
// action. Both render through `tom_webwork_core`'s single §7 entry points and
// hand the result to a host capability — the only part of either a host is the
// one able to do.
export 'src/export/clipboard_flow.dart';
export 'src/export/reference_loading.dart';
export 'src/export/print_flow.dart';

export 'src/ical/export_flow.dart';
export 'src/ical/import_flow.dart';

// Scripting (D33 §5.4): the result panel, and the pure value it renders. Both
// read a `WebworkScriptResult` from `tom_webwork_core` — the shell may not name
// `tom_webwork_scripts` (arc §5 rule 4), and has no reason to: a result is a
// core value, and the panel reports a run rather than starting one.
export 'src/scripting/script_actions.dart';
export 'src/scripting/script_controller.dart';
export 'src/scripting/script_section_body.dart';
export 'src/scripting/script_source_editor.dart';
export 'src/scripting/script_result_presentation.dart';
export 'src/scripting/script_result_panel.dart';

// Keys (P8). The port — `WebworkKeyMaterial`, `WebworkKeyStore`,
// `WebworkKeyRegistry` — lives in `tom_webwork_core`'s default entry point,
// because the D3 §1.2 `keys` group is read by things with no widget tree. The
// shell keeps the *flow* (hydrate, prompt, remember) and names no `kdbx` type;
// the KDBX binding is a composition root's to choose.
export 'src/keys/key_controller.dart';
export 'src/keys/key_fields.dart';
export 'src/keys/key_prompt.dart';

// Document lifecycle. `WebworkDocumentFormat` now lives in tom_webwork_core,
// which owns it because the storage backends switch on it.
export 'src/lifecycle/close_flow.dart';
export 'src/lifecycle/lifecycle_controller.dart';
export 'src/lifecycle/open_flow.dart';
export 'src/lifecycle/restore_flow.dart';
export 'src/lifecycle/integrate_dialog.dart';
export 'src/lifecycle/referenced_documents.dart';
export 'src/lifecycle/save_as_flow.dart';
export 'src/lifecycle/save_flow.dart';

// Shell.
export 'src/structure/section_picker.dart';
export 'src/structure/structure_dialogs.dart';
export 'src/structure/structure_flow.dart';
export 'src/actions/action_focus.dart';
export 'src/actions/action_table.dart';
export 'src/actions/context_menu_seam.dart';
export 'src/actions/new_section_flow.dart';
export 'src/shell/app_state.dart';
export 'src/shell/app_theme.dart';
export 'src/shell/created_section_notice.dart';
export 'src/shell/notices.dart';
export 'src/shell/document_properties.dart';
export 'src/shell/cache_controller.dart';
export 'src/shell/panels/agent_tools_settings_section.dart';
export 'src/shell/panels/scripting_settings_section.dart';
export 'src/shell/panels/cache_settings_section.dart';
export 'src/shell/preferences_controller.dart';
export 'src/shell/host_io.dart';
export 'src/shell/shell_actions.dart';
export 'src/shell/webwork_shell.dart';
export 'src/shell/desktop_shell.dart';
export 'src/shell/phone_shell.dart';
export 'src/shell/editor_pane.dart';
export 'src/shell/section_editor.dart';
export 'src/shell/section_source_view.dart';
export 'src/shell/formatting_group.dart';
export 'src/shell/icon_bar.dart';
export 'src/shell/status_line.dart';
export 'src/shell/clipboard_clear_chip.dart';
export 'src/shell/overlay_cluster.dart';
export 'src/shell/document_switcher.dart';
export 'src/shell/dialogs.dart';
export 'src/shell/forget_location.dart';
export 'src/shell/protected_clipboard_port.dart';
export 'src/shell/layout_persistence.dart';
export 'src/shell/panels/boards_panel.dart';
export 'src/shell/panels/categories_panel.dart';
export 'src/shell/panels/collaboration_panel.dart';
export 'src/shell/panels/explorer_panel.dart';
export 'src/shell/panels/search_panel.dart';
export 'src/shell/panels/settings_navigator.dart';
export 'src/shell/panels/settings_panel.dart';
export 'src/shell/panels/settings_storage_banner.dart';
export 'src/shell/panels/settings_scope.dart';
export 'src/shell/panels/device_settings_sections.dart';
export 'src/shell/panels/location_settings_sections.dart';
export 'src/shell/panels/account_settings_sections.dart';
export 'src/shell/device_settings_controller.dart';
export 'src/keys/token_keeper.dart';
export 'src/keys/token_prompt.dart';
export 'src/keys/sign_in.dart';
export 'src/shell/sign_in_indicator.dart';
export 'src/lifecycle/github_locations.dart';
export 'src/shell/panels/toc_panel.dart';
