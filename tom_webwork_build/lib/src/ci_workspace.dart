/// Where things are: the repository, its packages, Forge's core, the lock.
///
/// Everything here is *found*, never listed. The packages are the
/// `tom_webwork_*` directories that hold a `pubspec.yaml`, plus any package
/// nested one level inside one of them that carries its own `test/` tree (the
/// parent's suite does not run a nested package's tests), plus every package
/// under `reusable/` — the BSD packages kept in this repository until they
/// move to one of their own. A hand-kept list
/// was the woneqrc11 defect: a package added after the list was written is a
/// package nothing verifies, and nothing says so.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// One package the stages run over.
class WebworkCiPackage {
  const WebworkCiPackage({
    required this.name,
    required this.directory,
    required this.isFlutter,
  });

  /// The path relative to the repository root, `/`-separated
  /// (`tom_webwork_core`, `tom_webwork_forge/example`). Also the name its log
  /// carries, with `/` replaced by `.`.
  final String name;

  /// Absolute directory of the package.
  final String directory;

  /// Whether the package depends on the Flutter SDK, so is analysed and
  /// tested with `flutter` rather than `dart`.
  final bool isFlutter;

  /// The file-name form of [name].
  String get logName => name.replaceAll('/', '.');

  @override
  String toString() => name;
}

/// The repository and the workspace around it.
/// The test tags `:ui` runs and `:test` leaves to it: pixel comparisons
/// against baselines (`golden`) and whole user paths driven through the real
/// root with a screenshot per step (`ui-flow`).
const List<String> webworkCiUiTags = ['golden', 'ui-flow'];

class WebworkCiWorkspace {
  WebworkCiWorkspace({required this.repoRoot, this.workspaceRoot});

  /// Finds the repository from [from] (default: the current directory) by its
  /// `tom_repository.yaml` landmark, and the workspace by `.tom_metadata`.
  factory WebworkCiWorkspace.find({String? from}) {
    final start = Directory(from ?? Directory.current.path).absolute;
    final repo = _walkUp(
      start,
      (d) => File(p.join(d.path, 'tom_repository.yaml')).existsSync(),
    );
    if (repo == null) {
      throw StateError(
        'No tom_repository.yaml above ${start.path}: this is not inside the '
        'app_webwork repository, so there is nothing to verify.',
      );
    }
    final workspace = _walkUp(
      repo,
      (d) => Directory(p.join(d.path, '.tom_metadata')).existsSync(),
    );
    return WebworkCiWorkspace(
      repoRoot: repo.path,
      workspaceRoot: workspace?.path,
    );
  }

  /// Absolute path of the app_webwork repository root.
  final String repoRoot;

  /// Absolute path of the workspace (the container), or null when the
  /// repository is checked out on its own.
  final String? workspaceRoot;

  /// This package's own directory.
  String get buildPackageDir => p.join(repoRoot, 'tom_webwork_build');

  /// Every package, sorted by [WebworkCiPackage.name].
  List<WebworkCiPackage> discoverPackages() {
    final found = <WebworkCiPackage>[];
    for (final entity in Directory(repoRoot).listSync()) {
      if (entity is! Directory) continue;
      final base = p.basename(entity.path);
      if (!base.startsWith('tom_webwork_')) continue;
      final pubspec = File(p.join(entity.path, 'pubspec.yaml'));
      if (!pubspec.existsSync()) continue;
      found.add(_package(base, entity.path));
      for (final nested in entity.listSync()) {
        if (nested is! Directory) continue;
        final nestedBase = p.basename(nested.path);
        // Build output carries vendored pubspecs that are not ours.
        if (nestedBase.startsWith('.') || nestedBase == 'build') continue;
        if (File(p.join(nested.path, 'pubspec.yaml')).existsSync() &&
            Directory(p.join(nested.path, 'test')).existsSync()) {
          found.add(_package('$base/$nestedBase', nested.path));
        }
      }
    }
    final reusable = Directory(p.join(repoRoot, 'reusable'));
    if (reusable.existsSync()) {
      for (final entity in reusable.listSync()) {
        if (entity is! Directory) continue;
        if (!File(p.join(entity.path, 'pubspec.yaml')).existsSync()) continue;
        found.add(_package('reusable/${p.basename(entity.path)}', entity.path));
      }
    }
    found.sort((a, b) => a.name.compareTo(b.name));
    return found;
  }

  /// The package at [name] (`tom_webwork_core`), which must exist.
  WebworkCiPackage package(String name) {
    final dir = p.join(repoRoot, name);
    if (!File(p.join(dir, 'pubspec.yaml')).existsSync()) {
      throw StateError('$name has no pubspec.yaml under $repoRoot');
    }
    return _package(name, dir);
  }

  /// `tom_forge_core`'s directory, read from the `path:` dependency
  /// `tom_webwork_core` declares on it — so the suite run is the one core
  /// links, wherever the workspace puts Forge.
  String forgeCoreDir() =>
      _pathDependencyDir('tom_webwork_core', 'tom_forge_core');

  /// `tom_core_agent_sdk`'s directory, read from the `path:` dependency
  /// `tom_webwork_ai` declares on it — the package that carries the AI server
  /// the desktop build stages and installs.
  String agentSdkDir() =>
      _pathDependencyDir('tom_webwork_ai', 'tom_core_agent_sdk');

  /// The directory of [dependency], read from the `path:` dependency the
  /// package [package] of this repository declares on it.
  String _pathDependencyDir(String package, String dependency) {
    final dir = p.join(repoRoot, package);
    final yaml = loadYaml(File(p.join(dir, 'pubspec.yaml')).readAsStringSync());
    final dependencies = yaml is YamlMap ? yaml['dependencies'] : null;
    final spec = dependencies is YamlMap ? dependencies[dependency] : null;
    final path = spec is YamlMap ? spec['path'] : null;
    if (path is String) return p.normalize(p.join(dir, path));
    throw StateError(
      '$package/pubspec.yaml declares no path dependency on $dependency.',
    );
  }

  /// The Forge repository: the directory holding `tom_forge_core`.
  String _forgeRepoDir() => p.dirname(forgeCoreDir());

  /// Every package of the Forge repository (directories with a pubspec).
  List<WebworkCiPackage> forgePackages() {
    final forge = _forgeRepoDir();
    return [
      for (final entity in Directory(
        forge,
      ).listSync()..sort((a, b) => a.path.compareTo(b.path)))
        if (entity is Directory &&
            File(p.join(entity.path, 'pubspec.yaml')).existsSync())
          WebworkCiPackage(
            name: p.basename(entity.path),
            directory: entity.path,
            isFlutter: _isFlutter(entity.path),
          ),
    ];
  }

  /// The workspace lock every flutter-invoking session takes: `TOM_FLUTTER_LOCK`
  /// when set, else `<workspace>/ztmp/flutter.lock`, else (repository checked
  /// out on its own) `<repo>/ztmp/flutter.lock`.
  String flutterLockPath({Map<String, String>? environment}) {
    final env = environment ?? Platform.environment;
    final override = env['TOM_FLUTTER_LOCK'];
    if (override != null && override.isNotEmpty) return override;
    return p.join(workspaceRoot ?? repoRoot, 'ztmp', 'flutter.lock');
  }

  /// The UI tags [pkg]'s suite uses — those of [webworkCiUiTags] that some
  /// test file under its `test/` declares in an `@Tags([...])` annotation.
  ///
  /// Read from the files, not from `dart_test.yaml`: a tag declared there and
  /// used by no test would make `:ui` run an empty selection and call it
  /// green. Empty for a package with no such tests.
  List<String> uiTagsOf(WebworkCiPackage pkg) {
    final tests = Directory(p.join(pkg.directory, 'test'));
    if (!tests.existsSync()) return const [];
    final found = <String>{};
    // An annotation starts its line; the same text inside a string (a test
    // of this very scan) is not one.
    final annotation = RegExp(r'^@Tags\(\s*\[([^\]]*)\]', multiLine: true);
    for (final file in tests.listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      for (final m in annotation.allMatches(file.readAsStringSync())) {
        for (final tag in webworkCiUiTags) {
          if (m.group(1)!.contains("'$tag'") ||
              m.group(1)!.contains('"$tag"')) {
            found.add(tag);
          }
        }
      }
    }
    return [
      for (final tag in webworkCiUiTags)
        if (found.contains(tag)) tag,
    ];
  }

  /// Every package whose suite has UI tests, with the tags it uses.
  Map<WebworkCiPackage, List<String>> uiPackages() => {
    for (final pkg in discoverPackages())
      if (uiTagsOf(pkg) case final tags when tags.isNotEmpty) pkg: tags,
  };

  WebworkCiPackage _package(String name, String dir) =>
      WebworkCiPackage(name: name, directory: dir, isFlutter: _isFlutter(dir));
}

bool _isFlutter(String dir) {
  final yaml = loadYaml(File(p.join(dir, 'pubspec.yaml')).readAsStringSync());
  if (yaml is! YamlMap) return false;
  final flutter = (yaml['dependencies'] as YamlMap?)?['flutter'];
  return flutter is YamlMap && flutter['sdk'] == 'flutter';
}

Directory? _walkUp(Directory start, bool Function(Directory) landmark) {
  var dir = start.absolute;
  while (true) {
    if (landmark(dir)) return dir;
    final parent = dir.parent;
    if (parent.path == dir.path) return null;
    dir = parent;
  }
}
