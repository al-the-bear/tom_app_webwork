/// A YAML file as a collapsible tree beside its source.
///
/// Edits happen in the source; the tree follows the last good parse, and
/// selecting a node selects its source range. The file is validated against
/// the schema its `yaml-language-server` comment names, and each finding is
/// shown at the line it concerns. A parse error is shown at its line, with
/// the tree of the last good parse greyed out beneath it.
///
/// The todo editor's *Source* view is this editor, over the same file.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_file_session/tom_file_session.dart';
import 'package:yaml/yaml.dart';

import '../file_editor/file_editor_host.dart';
import '../file_editor/session_listenable.dart';
import '../file_editor/schema_cache.dart';
import '../file_editor/text_source.dart';
import 'yaml_highlight.dart';

/// One finding of a YAML file's validation, at its 1-based [line].
class TomYamlIssue {
  const TomYamlIssue(this.message, {this.line, this.start, this.end});

  final String message;
  final int? line;

  /// The source range the finding concerns, when it is known.
  final int? start;
  final int? end;
}

/// The node at JSON pointer [pointer] (`/a/0/b`) of [root], or null.
YamlNode? tomYamlNodeAt(YamlNode root, String pointer) {
  var node = root;
  if (pointer.isEmpty) return node;
  for (final raw in pointer.substring(1).split('/')) {
    final part = raw.replaceAll('~1', '/').replaceAll('~0', '~');
    if (node is YamlMap) {
      final next = node.nodes[part];
      if (next == null) return node;
      node = next;
    } else if (node is YamlList) {
      final i = int.tryParse(part);
      if (i == null || i >= node.nodes.length) return node;
      node = node.nodes[i];
    } else {
      return node;
    }
  }
  return node;
}

/// A YAML file's editor, inside its file tab.
class TomYamlFileEditor extends StatefulWidget {
  const TomYamlFileEditor({
    super.key,
    required this.host,
  });

  final TomYamlEditorHost host;

  @override
  State<TomYamlFileEditor> createState() => _YamlEditorState();
}

class _YamlEditorState extends State<TomYamlFileEditor> {
  final GlobalKey<TomTextSourceState> _source = GlobalKey();
  final Set<String> _collapsed = {};

  String? _parsedText;
  YamlNode? _good;
  String? _error;
  int? _errorLine;

  String? _validatedText;
  List<TomYamlIssue> _issues = const [];
  String? _note;
  bool _validating = false;

  ForgeFileSession get _session => widget.host.session;

  void _parse(String text) {
    if (_parsedText == text) return;
    _parsedText = text;
    try {
      _good = loadYamlNode(text);
      _error = null;
      _errorLine = null;
    } on YamlException catch (e) {
      _error = e.message;
      _errorLine = (e.span?.start.line ?? 0) + 1;
    }
    unawaited(_validate(text));
  }

  Future<void> _validate(String text) async {
    final node = _good;
    if (_error != null || node == null) {
      // Reached from the build that parsed [text], so no rebuild is asked.
      _issues = const [];
      _validatedText = text;
      return;
    }
    _validating = true;
    final resolution = await widget.host.schemas.resolve(
      tomYamlSchemaRefOf(text),
      widget.host.filePath,
      instead: 'no schema was',
    );
    _validating = false;
    if (!mounted || _session.text != text) return;
    final schema = resolution.schema;
    final issues = <TomYamlIssue>[];
    if (schema != null) {
      final result = schema.validate(tomJsonOf(node.value));
      for (final error in result.errors) {
        final at = tomYamlNodeAt(node, error.instancePath);
        issues.add(
          TomYamlIssue(
            '${error.instancePath.isEmpty ? '' : '${error.instancePath}: '}'
            '${error.message}',
            line: at == null ? null : at.span.start.line + 1,
            start: at?.span.start.offset,
            end: at?.span.end.offset,
          ),
        );
      }
    }
    setState(() {
      _issues = issues;
      _note =
          resolution.note ??
          (resolution.path == null
              ? null
              : 'Checked against ${resolution.path}');
      _validatedText = text;
    });
  }

  void _select(int start, int end) =>
      _source.currentState?.selectRange(start, end);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: TomFileSessionListenable(_session),
        builder: (context, _) => _build(context),
      );

  Widget _build(BuildContext context) {
    final session = _session;
    final text = session.text;
    _parse(text);
    final theme = Theme.of(context);
    final readOnly = session.readOnlyReason != null;
    final valid = _error == null && _issues.isEmpty;
    final checked = _validatedText == text && !_validating;
    return Column(
      key: const Key('tom-yaml-editor'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
          child: Row(
            children: [
              if (checked)
                Tooltip(
                  message: _note ?? 'The file names no schema',
                  child: Chip(
                    key: const Key('tom-yaml-validity'),
                    visualDensity: VisualDensity.compact,
                    avatar: Icon(
                      valid ? Icons.check_circle_outline : Icons.error_outline,
                      size: 16,
                      color: valid
                          ? theme.colorScheme.primary
                          : theme.colorScheme.error,
                    ),
                    label: Text(
                      _error != null
                          ? 'Does not parse'
                          : valid
                          ? 'Valid'
                          : '${_issues.length} '
                                '${_issues.length == 1 ? 'problem' : 'problems'}',
                    ),
                  ),
                ),
              const SizedBox(width: 8),
              if (readOnly)
                Expanded(
                  child: Text(
                    session.readOnlyReason!,
                    style: theme.textTheme.labelSmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                )
              else
                const Spacer(),
              IconButton(
                key: const Key('tom-yaml-find'),
                tooltip: 'Find in file',
                onPressed: () => _source.currentState?.openSearch(),
                icon: const Icon(Icons.search, size: 18),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 360,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_error != null)
                      Material(
                        key: const Key('tom-yaml-error'),
                        color: theme.colorScheme.errorContainer,
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Text(
                            'Line $_errorLine: $_error',
                            style: TextStyle(
                              color: theme.colorScheme.onErrorContainer,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                    Expanded(
                      child: Opacity(
                        opacity: _error == null ? 1 : 0.45,
                        child: _good == null
                            ? const SizedBox.shrink()
                            : Builder(builder: (context) {
                                // Laid out lazily: a large file's tree is
                                // only drawn where it is scrolled to.
                                final rows = _treeRows(_good!, '', null, 0);
                                return ListView.builder(
                                  key: const Key('tom-yaml-tree'),
                                  padding: const EdgeInsets.all(8),
                                  itemCount: rows.length,
                                  itemBuilder: (context, i) => rows[i],
                                );
                              }),
                      ),
                    ),
                    if (_issues.isNotEmpty) ...[
                      const Divider(height: 1),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 160),
                        child: ListView(
                          key: const Key('tom-yaml-issues'),
                          shrinkWrap: true,
                          children: [
                            for (final issue in _issues)
                              ListTile(
                                dense: true,
                                leading: Icon(
                                  Icons.error_outline,
                                  size: 16,
                                  color: theme.colorScheme.error,
                                ),
                                title: Text(
                                  issue.message,
                                  style: const TextStyle(fontSize: 12),
                                ),
                                subtitle: issue.line == null
                                    ? null
                                    : Text('Line ${issue.line}'),
                                onTap: issue.start == null
                                    ? null
                                    : () => _select(issue.start!, issue.end!),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: TomTextSource(
                  key: _source,
                  text: text,
                  readOnly: readOnly,
                  onSelectionMoved: session.endGesture,
                  highlighter: tomYamlHighlight,
                  onChanged: (next) => session.edit(
                    next,
                    'Edit ${widget.host.name}',
                    group: 'typing',
                  ),
                  onUndo: () =>
                      unawaited(widget.host.undo(context)),
                  onRedo: () =>
                      unawaited(widget.host.redo(context)),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// The rows for [node] at [path], labelled [label], [depth] deep.
  List<Widget> _treeRows(YamlNode node, String path, String? label, int depth) {
    final theme = Theme.of(context);
    final rows = <Widget>[];
    final isBranch = node is YamlMap || node is YamlList;
    final open = !_collapsed.contains(path);
    final (type, preview) = switch (node) {
      YamlMap() => ('map', '${node.nodes.length} keys'),
      YamlList() => ('list', '${node.nodes.length} items'),
      YamlScalar(:final value) => (
        switch (value) {
          null => 'null',
          bool() => 'bool',
          int() => 'int',
          double() => 'float',
          _ => 'string',
        },
        '$value',
      ),
      _ => ('', ''),
    };
    if (label != null) {
      rows.add(
        InkWell(
          key: Key('tom-yaml-node-$path'),
          onTap: () => _select(node.span.start.offset, node.span.end.offset),
          child: Padding(
            padding: EdgeInsets.only(left: 14.0 * depth, top: 2, bottom: 2),
            child: Row(
              children: [
                SizedBox(
                  width: 20,
                  child: isBranch
                      ? InkWell(
                          onTap: () => setState(() {
                            if (!_collapsed.remove(path)) _collapsed.add(path);
                          }),
                          child: Icon(
                            open ? Icons.expand_more : Icons.chevron_right,
                            size: 16,
                          ),
                        )
                      : null,
                ),
                Text(
                  label,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.primary,
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    isBranch ? preview : preview.replaceAll('\n', '⏎'),
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isBranch ? theme.colorScheme.onSurfaceVariant : null,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  type,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (isBranch && (open || label == null)) {
      final childDepth = label == null ? depth : depth + 1;
      if (node is YamlMap) {
        for (final e in node.nodes.entries) {
          final key = '${(e.key as YamlNode).value}';
          rows.addAll(_treeRows(e.value, '$path/$key', key, childDepth));
        }
      } else if (node is YamlList) {
        for (var i = 0; i < node.nodes.length; i++) {
          rows.addAll(_treeRows(node.nodes[i], '$path/$i', '[$i]', childDepth));
        }
      }
    }
    return rows;
  }
}
