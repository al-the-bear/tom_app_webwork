/// Webwork core document model + plaintext YAML bundle serialization.
///
/// This entry point is the **plaintext, network-free, platform-neutral path**,
/// and it is kept that way by three seams rather than by three packages:
///
/// - it must never import `package:kdbx` (GPL-3.0) — the KDBX serializer lives
///   behind `package:tom_webwork_core/tom_webwork_kdbx.dart` (strategy §2.1,
///   constraint 4);
/// - it must never import `package:tom_github_api` or an HTTP stack — the
///   GitHub storage backend lives behind
///   `package:tom_webwork_core/tom_webwork_github.dart` (overarching spec §5,
///   obligation S26: *core stays network-free*);
/// - it must never import `dart:io` — the local-filesystem backend lives
///   behind `package:tom_webwork_core/tom_webwork_io.dart`, because D3 §5
///   gives web a GitHub backend and *no* local filesystem.
///
/// Re-exporting any of them from here would make the seam decorative: every
/// consumer of the default entry point would link the dependency whether or not
/// it ever opens a remote, encrypted, or on-disk document — and in the
/// `dart:io` case, would lose the web platform outright.
///
/// The `dart:io` seam is the one that needs a real guard rather than a
/// convention, and the guard is the **import audit**, not the compiler:
/// dart2js *accepts* `dart:io`, linking web stubs that throw when called, so a
/// leak surfaces as a browser crash on an unexercised path rather than as a
/// failed build. `tool/package_seams.dart` walks this library's in-package
/// import closure on every CI run — file by file through
/// `lib/src/collaboration/`, since a barrel walk only proves that nothing
/// exported *today* reaches the banned side — and bans
/// `package:tom_forge_core/tom_forge_core.dart` by URI, because the closure
/// walk stops at package boundaries and that barrel's file-system libraries
/// import `dart:io` behind it. `wonecodeprpb3_web_safe_core_test.dart`
/// additionally compiles this library with dart2js, which catches the errors
/// dart2js *does* raise (`dart:ffi`, `dart:mirrors`, unsupported constructs).
library;

export 'src/agents/agent_audit.dart';
export 'src/agents/agent_binding.dart';
export 'src/agents/agent_invocation.dart';
export 'src/agents/agent_scope.dart';
export 'src/agents/agent_tool.dart';
export 'src/agents/agent_tool_set.dart';
export 'src/ai/ai_error.dart';
export 'src/ai/ai_provider.dart';
export 'src/ai/ai_sessions.dart';
export 'src/ai/context_assembler.dart';
export 'src/ai/generated_text.dart';
export 'src/ai/node_discovery.dart';
export 'src/ai/live_trail.dart';
export 'src/ai/live_trail_writer.dart';
export 'src/ai/summary_trail.dart';
export 'src/ai/trail_entries.dart';
export 'src/ai/trail_event.dart';
export 'src/categories/category_resolver.dart';
export 'src/clipboard/protected_clipboard.dart';
export 'src/collaboration/annotation_journal.dart';
export 'src/collaboration/annotation_edit.dart';
export 'src/collaboration/annotation_merge.dart';
export 'src/collaboration/annotation_store.dart';
export 'src/collaboration/backend_selection.dart';
export 'src/collaboration/collaboration_container.dart';
export 'src/collaboration/collaboration_settings.dart';
export 'src/collaboration/container_codec.dart';
export 'src/collaboration/sidecar_store.dart';
export 'src/diagnostics/diagnostics.dart';
export 'src/diagnostics/script_run_diagnostics.dart';
export 'src/formula/formula_engine.dart';
export 'src/formula/formula_value.dart';
export 'src/formula/formula_functions.dart';
export 'src/formula/formula_backend.dart';
export 'src/formula/formula_lowering.dart';
export 'src/formula/sheet_engines.dart';
export 'src/keys/key_material.dart';
export 'src/keys/key_registry.dart';
export 'src/keys/key_store.dart';
export 'src/ical/ical_import.dart';
export 'src/ical/icalendar.dart';
export 'src/model/annotation.dart';
export 'src/model/asset.dart';
export 'src/model/appointment.dart';
export 'src/model/appointment_times.dart';
export 'src/model/board.dart';
export 'src/model/board_drop.dart';
export 'src/model/board_projection.dart';
export 'src/model/boards_overview.dart';
export 'src/model/calendar_editing.dart';
export 'src/model/change_event.dart';
export 'src/model/collaboration.dart';
export 'src/model/comment.dart';
export 'src/model/content_hash.dart';
export 'src/model/conflict.dart';
export 'src/model/mutation.dart';
export 'src/model/new_section_content.dart';
export 'src/model/dataset.dart';
export 'src/model/document.dart';
export 'src/model/errors.dart';
export 'src/model/event_index.dart';
export 'src/model/format_migration.dart';
export 'src/model/format_version.dart';
export 'src/model/password.dart';
export 'src/model/password_exclusion.dart';
export 'src/model/password_fields.dart';
export 'src/model/preferences.dart';
export 'src/model/preview_then_apply.dart';
export 'src/model/protected_value.dart';
export 'src/model/recurrence.dart';
export 'src/model/locator.dart';
export 'src/model/ref.dart';
export 'src/model/rebased_heading.dart';
export 'src/model/ref_resolver.dart';
export 'src/model/rich_text.dart';
export 'src/model/rich_text_sets.dart';
export 'src/model/web_embed.dart';
export 'src/model/script.dart';
export 'src/model/section.dart';
export 'src/model/section_index_target.dart';
export 'src/model/sheet.dart';
export 'src/model/slug.dart';
export 'src/model/todo.dart';
export 'src/model/todo_index.dart';
export 'src/model/todo_list.dart';
export 'src/model/todo_transfer.dart';
export 'src/model/tree_path.dart';
export 'src/model/undo.dart';
export 'src/formula/formula_rewrite.dart';
export 'src/formula/sheet_clipboard.dart';
export 'src/ops/annotation_follow.dart';
export 'src/ops/extract.dart';
export 'src/ops/extraction.dart';
export 'src/ops/inline.dart';
export 'src/ops/reference.dart';
export 'src/ops/relocate.dart';
export 'src/ops/resolve_conflict.dart';
export 'src/ops/section_refs.dart';
export 'src/ops/sheet_structure.dart';
export 'src/ops/promote_todo.dart';
export 'src/ops/instantiate.dart';
export 'src/ops/integrate.dart';
export 'src/ops/ingest.dart';
export 'src/query/backlink_index.dart';
export 'src/query/index_contract.dart';
export 'src/query/property_query.dart';
export 'src/query/property_sort.dart';
export 'src/scripting/cancellation.dart';
export 'src/scripting/content_views.dart';
export 'src/scripting/dom.dart';
export 'src/scripting/dom_command.dart';
export 'src/scripting/script_host_contract.dart';
export 'src/scripting/script_output.dart';
export 'src/scripting/script_permissions.dart';
export 'src/scripting/script_run_record.dart';
export 'src/scripting/script_splice.dart';
export 'src/search/search.dart';
export 'src/search/section_text.dart';
export 'src/serialize/export_backend.dart';
export 'src/serialize/html_document_emitter.dart';
export 'src/serialize/html_emitter.dart';
export 'src/serialize/plain_text_emitter.dart';
export 'src/serialize/print_job.dart';
export 'src/serialize/section_projection.dart';
export 'src/serialize/serialize_visitor.dart';
export 'src/serialize/serialized_block.dart';
export 'src/serialize/slide_list.dart';
export 'src/settings/agent_tool_settings.dart';
export 'src/settings/ai_settings.dart';
export 'src/settings/device_settings.dart';
export 'src/settings/identity.dart';
export 'src/settings/publishing_settings.dart';
export 'src/settings/location_prefix.dart';
export 'src/settings/roaming_preferences.dart';
export 'src/settings/scripting_settings.dart';
export 'src/settings/secret_store.dart';
export 'src/settings/location_forgetting.dart';
export 'src/settings/location_registry.dart';
export 'src/settings/storage_location.dart';
export 'src/storage/backoff_policy.dart';
export 'src/storage/commit_progress.dart';
export 'src/storage/document_codec.dart';
export 'src/storage/document_format.dart';
export 'src/storage/document_store.dart';
export 'src/storage/lfs_pointer.dart';
export 'src/storage/object_ceiling.dart';
export 'src/storage/recording_medium.dart';
export 'src/storage/storage.dart';
export 'src/storage/storage_failure.dart';
export 'src/storage/storage_cache.dart';
export 'src/storage/token_source.dart';
export 'src/github/github_locator.dart';
export 'src/store/bundle_medium.dart';
export 'src/store/bundle_store.dart';
export 'src/store/merge.dart';
export 'src/sync/commit_journal.dart';
export 'src/sync/sync_engine.dart';
export 'src/sync/sync_scheduler.dart';
export 'src/sync/sync_settings.dart';
export 'src/sync/sync_state.dart';
export 'src/sync/sync_unit.dart';
export 'src/toc/toc.dart';
export 'src/yaml/document_snapshot.dart';
export 'src/yaml/section_codec.dart';
export 'src/yaml/yaml_writer.dart';
