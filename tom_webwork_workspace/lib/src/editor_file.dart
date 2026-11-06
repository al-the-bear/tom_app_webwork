/// D36 §8, §9: a file shown in one of Forge's editors — the Markdown editor
/// (`tom_md_editor`) or the YAML editor (`tom_yaml_editor`) — whose one
/// history the editor's controller keeps (D-D37-6, Forge's history contract).
///
/// The file's [ForgeFileSession] stays what every file tab answers through:
/// it holds the text, says whether it is dirty, saves it as splices, and
/// notices a change on disk. Every change of the controller's text is put
/// into the session; a text that comes into the session from outside — a
/// reload, *Take theirs*, a discard — is adopted by the controller as content
/// from outside, its history cleared. Undo and redo are the controller's.
library;

import 'package:flutter/foundation.dart';
import 'package:tom_file_session/tom_file_session.dart';
import 'package:tom_md_editor/tom_md_editor.dart';
import 'package:tom_yaml_editor/tom_yaml_editor.dart';

/// One file bound to the controller [C] that keeps its history.
class WebworkEditorFile<C extends ChangeNotifier> {
  WebworkEditorFile._({
    required this.session,
    required this.name,
    required this.controller,
    required String Function() textOf,
    required void Function(String text) adopt,
    required void Function() undo,
    required void Function() redo,
    required bool Function() canUndo,
    required bool Function() canRedo,
  })  : _textOf = textOf,
        _adopt = adopt,
        _undo = undo,
        _redo = redo,
        _canUndo = canUndo,
        _canRedo = canRedo {
    controller.addListener(_onController);
    session.addListener(_onSession);
    _onSession();
  }

  /// A Markdown file in Forge's Markdown editor.
  static WebworkEditorFile<MdEditorController> markdown(
    ForgeFileSession session, {
    required String name,
  }) {
    final controller = MdEditorController(uri: session.uri);
    return WebworkEditorFile._(
      session: session,
      name: name,
      controller: controller,
      textOf: () => controller.markdown,
      adopt: controller.replaceContent,
      undo: controller.undo,
      redo: controller.redo,
      canUndo: () => controller.canUndo,
      canRedo: () => controller.canRedo,
    );
  }

  /// A YAML file in Forge's YAML editor.
  static WebworkEditorFile<YamlEditorController> yaml(
    ForgeFileSession session, {
    required String name,
  }) {
    final controller = YamlEditorController(uri: session.uri);
    return WebworkEditorFile._(
      session: session,
      name: name,
      controller: controller,
      textOf: () => controller.sourceText,
      adopt: controller.replaceContent,
      undo: controller.undo,
      redo: controller.redo,
      canUndo: () => controller.canUndo,
      canRedo: () => controller.canRedo,
    );
  }

  /// The file.
  final ForgeFileSession session;

  /// The file's name, as the session's entries name it (`Edit notes.md`).
  final String name;

  /// The controller keeping the file's history.
  final C controller;

  final String Function() _textOf;
  final void Function(String text) _adopt;
  final void Function() _undo;
  final void Function() _redo;
  final bool Function() _canUndo;
  final bool Function() _canRedo;

  var _crlf = false;
  var _loaded = false;

  /// Set while the controller takes text from the session: what it then
  /// reports is the session's own text and is not written back (a file with
  /// mixed line endings would otherwise be rewritten by opening it).
  var _adopting = false;

  /// The controller's text (`\n` line endings).
  String get text => _textOf();

  bool get canUndo => _canUndo();
  bool get canRedo => _canRedo();

  void undo() => _undo();
  void redo() => _redo();

  /// The controllers see `\n`; a CRLF file is written back with CRLF.
  String _toEditor(String text) => text.replaceAll('\r\n', '\n');
  String _toFile(String text) => _crlf ? text.replaceAll('\n', '\r\n') : text;

  void _onSession() {
    if (session.state != ForgeFileSessionState.ready) return;
    if (!_loaded) {
      _loaded = true;
      _crlf = session.text.contains('\r\n');
    }
    final fromFile = _toEditor(session.text);
    // The session holds what the controller wrote, unless the text came from
    // outside it; only then does the controller take it, history cleared.
    if (fromFile == _textOf()) return;
    _adopting = true;
    try {
      _adopt(fromFile);
    } finally {
      _adopting = false;
    }
  }

  void _onController() {
    if (_adopting || !_loaded || session.readOnlyReason != null) return;
    final text = _toFile(_textOf());
    if (text != session.text) {
      session.edit(text, 'Edit $name', group: 'typing');
    }
  }

  void dispose() {
    controller.removeListener(_onController);
    session.removeListener(_onSession);
    controller.dispose();
  }
}
