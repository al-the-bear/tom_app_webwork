/// D36 §9: a YAML file in a tab, in Forge's YAML editor (`tom_yaml_editor`)
/// — the tree beside the source, both editable — over the file's session.
library;

import 'package:flutter/material.dart';
import 'package:tom_yaml_editor/tom_yaml_editor.dart';

import 'editor_file.dart';

/// The YAML editor over [file].
class WebworkYamlFileView extends StatelessWidget {
  const WebworkYamlFileView({super.key, required this.file});

  final WebworkEditorFile<YamlEditorController> file;

  @override
  Widget build(BuildContext context) => KeyedSubtree(
        key: const Key('webwork-yaml-editor'),
        child: YamlSchemaEditor(
          controller: file.controller,
          theme: Theme.of(context).brightness == Brightness.dark
              ? YamlEditorTheme.dark()
              : YamlEditorTheme.light(),
          readOnly: file.session.readOnlyReason != null,
        ),
      );
}
