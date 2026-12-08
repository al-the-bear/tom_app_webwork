/// D36 §5.2: how each kind of file looks in the tree.
library;

import 'package:flutter/material.dart';
import 'package:tom_file_system/tom_file_system.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

import '../workspace_browser.dart';

/// The icon, colour and dimming of [node]'s row.
///
/// Colour separates the two families of todo file the user must not confuse:
/// quest todo files in the primary colour, session todo files in the tertiary
/// one, archived and deleted siblings dimmed and struck through. The colours
/// come from the theme's scheme, so the light and dark themes need no second
/// table.
({IconData icon, Color? color, bool dimmed, String? badge}) webworkTreeStyle(
  WebworkFileTreeNode node,
  ColorScheme scheme,
) {
  if (node.isFolder) {
    return (
      icon: node.entry.kind == TomFileEntryKind.link
          ? Icons.folder_special_outlined
          : Icons.folder_outlined,
      color: null,
      dimmed: false,
      badge: null,
    );
  }
  final name = node.name;
  final todo = node.todo;
  if (todo != null) {
    final sibling = todo.sibling != TomTodoFileSibling.live;
    return (
      icon: Icons.checklist,
      color: switch (todo.family) {
        TomTodoFileFamily.quest => scheme.primary,
        TomTodoFileFamily.session => scheme.tertiary,
        TomTodoFileFamily.issues => scheme.error,
        TomTodoFileFamily.other => null,
      },
      dimmed: sibling,
      badge: switch (todo.sibling) {
        TomTodoFileSibling.live => null,
        TomTodoFileSibling.archived => 'archived',
        TomTodoFileSibling.deleted => 'deleted',
      },
    );
  }
  final IconData icon = switch (node.kind) {
    WebworkFileKind.document => Icons.description,
    WebworkFileKind.markdown when name.startsWith('overview.') =>
      Icons.menu_book_outlined,
    WebworkFileKind.markdown when name.startsWith('quest-notes.') =>
      Icons.sticky_note_2_outlined,
    WebworkFileKind.markdown when name.startsWith('progress.') =>
      Icons.timeline,
    WebworkFileKind.markdown when name.startsWith('live-trail') =>
      Icons.receipt_long_outlined,
    WebworkFileKind.markdown => Icons.article_outlined,
    WebworkFileKind.env => Icons.key_outlined,
    WebworkFileKind.yaml => Icons.data_object,
    WebworkFileKind.todoFile => Icons.checklist,
    WebworkFileKind.binary => Icons.insert_drive_file_outlined,
    WebworkFileKind.text || null => _plainIcon(name),
  };
  return (
    icon: icon,
    color: node.kind == WebworkFileKind.document ? scheme.secondary : null,
    dimmed: false,
    badge: null,
  );
}

/// The icon of a file no kind row claims. The kind is still decided by name
/// alone (D36 §5.1) and opening such a file reads its bytes; the icon only
/// avoids drawing an image or an archive as a page of text.
IconData _plainIcon(String name) {
  final dot = name.lastIndexOf('.');
  final ext = dot <= 0 ? '' : name.substring(dot + 1).toLowerCase();
  return switch (ext) {
    'png' || 'jpg' || 'jpeg' || 'gif' || 'webp' || 'bmp' || 'svg' || 'ico' ||
    'heic' || 'tif' || 'tiff' =>
      Icons.image_outlined,
    'pdf' => Icons.picture_as_pdf_outlined,
    'zip' || 'gz' || 'tgz' || 'tar' || 'xz' || '7z' || 'bin' || 'exe' ||
    'dll' || 'so' || 'dylib' || 'class' || 'jar' || 'wasm' || 'kdbx' =>
      Icons.insert_drive_file_outlined,
    _ => Icons.notes,
  };
}
