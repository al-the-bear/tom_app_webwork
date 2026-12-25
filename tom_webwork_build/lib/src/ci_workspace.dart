/// Where things are: the repositories, their packages, Forge's core, the lock.
///
/// Everything here is *found*, never listed. Webwork's packages live in two
/// repositories: its applications and their tooling in `app_webwork` (this
/// one), its libraries in `tom_forge_modules` beside Forge's (the
/// [WebworkCiWorkspace.librariesRoot], found from the path dependency an
/// application declares on `tom_webwork_core`). The packages are the
/// `tom_webwork_*` directories of both that hold a `pubspec.yaml`, plus any
/// package nested one level inside one of them that carries its own `test/`
/// tree (the parent's suite does not run a nested package's tests). Packages
/// outside them that Webwork takes by path run in `:shared`. A directory
/// holding `buildkit_skip.yaml` (a probe, measured by hand) is not one of them.
/// A hand-kept list
/// would be a defect: a package added after the list was written would be a
/// package nothing verifies, and nothing would say so.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:tom_build_base/ci.dart';
import 'package:tom_build_base/seams.dart'
    show resolveRepositoryRoot, resolveWorkspaceRoot;
import 'package:yaml/yaml.dart';

/// The repository and the workspace around it.
/// The test tags `:ui` runs and `:test` leaves to it: pixel comparisons
/// against baselines (`golden`) and whole user paths driven through the real
/// root with a screenshot per step (`ui-flow`).
const List<String> webworkCiUiTags = ['golden', 'ui-flow'];

class WebworkCiWorkspace {
  WebworkCiWorkspace({
    required this.repoRoot,
    this.workspaceRoot,
    String? librariesRoot,
  }) : _librariesRoot = librariesRoot;

  /// Finds the repository from [from] (default: the current directory) by its
  /// `tom_repository.yaml` landmark, and the workspace by
  /// `buildkit_master.yaml`.
  factory WebworkCiWorkspace.find({String? from}) {
    final start = Directory(from ?? Directory.current.path).absolute.path;
    final String repo;
    try {
      repo = resolveRepositoryRoot(start);
    } on StateError {
      throw StateError(
        'No tom_repository.yaml above $start: this is not inside the '
        'app_webwork repository, so there is nothing to verify.',
      );
    }
    String? workspace;
    try {
      workspace = resolveWorkspaceRoot(repo);
    } on StateError {
      workspace = null;
    }
    return WebworkCiWorkspace(repoRoot: repo, workspaceRoot: workspace);
  }

  /// Absolute path of the app_webwork repository root.
  final String repoRoot;

  /// Absolute path of the workspace (the container), or null when the
  /// repository is checked out on its own.
  final String? workspaceRoot;

  final String? _librariesRoot;

  /// The application whose path dependency on `tom_webwork_core` names where
  /// Webwork's libraries are.
  static const librariesWitness = 'tom_webwork_app';

  /// Absolute path of the repository holding Webwork's libraries
  /// (`tom_ai/modules_forge`): the directory of the `tom_webwork_core`
  /// [librariesWitness] depends on by path. Null when this repository has no
  /// such application or it takes `tom_webwork_core` from inside this
  /// repository, so every package is here.
  String? get librariesRoot {
    if (_librariesRoot != null) return p.normalize(_librariesRoot);
    final app = p.join(repoRoot, librariesWitness);
    if (!File(p.join(app, 'pubspec.yaml')).existsSync()) return null;
    final libraries = p.dirname(
      _pathDependencyDir(librariesWitness, 'tom_webwork_core'),
    );
    return p.equals(libraries, p.normalize(repoRoot)) ? null : libraries;
  }

  /// The roots Webwork's packages are found under: this repository, then the
  /// libraries' repository when it is another one.
  List<String> get _packageRoots => [repoRoot, ?librariesRoot];

  /// This package's own directory.
  String get buildPackageDir => p.join(repoRoot, 'tom_webwork_build');

  /// Every package, sorted by [CiPackage.name].
  List<CiPackage> discoverPackages() {
    final found = <CiPackage>[];
    for (final entity in [
      for (final root in _packageRoots) ...Directory(root).listSync(),
    ]) {
      if (entity is! Directory) continue;
      final base = p.basename(entity.path);
      if (!base.startsWith('tom_webwork_')) continue;
      final pubspec = File(p.join(entity.path, 'pubspec.yaml'));
      if (!pubspec.existsSync()) continue;
      // A probe (`buildkit_skip.yaml`, the marker buildkit's scans honour) is
      // measured by hand, not built or tested by the CI.
      if (File(p.join(entity.path, 'buildkit_skip.yaml')).existsSync()) {
        continue;
      }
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
    found.sort((a, b) => a.name.compareTo(b.name));
    return found;
  }

  /// The package at [name] (`tom_webwork_core`), in either repository; it
  /// must exist.
  CiPackage package(String name) {
    for (final root in _packageRoots) {
      final dir = p.join(root, name);
      if (File(p.join(dir, 'pubspec.yaml')).existsSync()) {
        return _package(name, dir);
      }
    }
    throw StateError(
      '$name has no pubspec.yaml under ${_packageRoots.join(' or ')}',
    );
  }

  /// `tom_forge_core`'s directory, read from the `path:` dependency
  /// `tom_webwork_core` declares on it — so the suite run is the one core
  /// links, wherever the workspace puts Forge.
  String _forgeCoreDir() =>
      _pathDependencyDir('tom_webwork_core', 'tom_forge_core');

  /// The packages outside Webwork's own that Webwork reaches by `path:`
  /// dependency, sorted by name: the `dependencies` and `dev_dependencies` of
  /// every package [discoverPackages] finds, then, transitively, the
  /// `dependencies` of each package reached that way. A path dependency puts
  /// that package's suite on Webwork's correctness surface; its own dev
  /// dependencies are its suite's business, so the walk does not follow them.
  /// Each is named by its path relative to the workspace (the repository's
  /// parent when there is none), so `tom_ai/modules/tom_formula`.
  List<CiPackage> sharedPackages() {
    final repo = p.normalize(repoRoot);
    final root = workspaceRoot ?? p.dirname(repo);
    final own = discoverPackages();
    bool isWebwork(String target) =>
        target == repo ||
        p.isWithin(repo, target) ||
        own.any(
          (pkg) =>
              p.equals(pkg.directory, target) ||
              p.isWithin(pkg.directory, target),
        );
    final reached = <String>{};
    final queue = <String>[];
    void visit(String dir, {required bool withDev}) {
      for (final target in _pathDependencies(dir, withDev: withDev)) {
        if (isWebwork(target)) continue;
        if (reached.add(target)) queue.add(target);
      }
    }

    for (final pkg in own) {
      visit(pkg.directory, withDev: true);
    }
    while (queue.isNotEmpty) {
      visit(queue.removeLast(), withDev: false);
    }
    return [for (final dir in reached) CiPackage.at(root, dir)]
      ..sort((a, b) => a.name.compareTo(b.name));
  }

  /// The `name:` [pkg]'s pubspec declares, which is not always its
  /// directory's.
  String pubspecName(CiPackage pkg) {
    final yaml = loadYaml(
      File(p.join(pkg.directory, 'pubspec.yaml')).readAsStringSync(),
    );
    final name = yaml is YamlMap ? yaml['name'] : null;
    return name is String ? name : p.basename(pkg.directory);
  }

  /// The directories of [dir]'s `path:` dependencies, normalised; with
  /// [withDev], its `dev_dependencies` too. A target without a `pubspec.yaml`
  /// is an error naming both ends, since `pub get` would refuse it anyway.
  List<String> _pathDependencies(String dir, {required bool withDev}) {
    final yaml = loadYaml(File(p.join(dir, 'pubspec.yaml')).readAsStringSync());
    if (yaml is! YamlMap) return const [];
    final targets = <String>[];
    for (final section in ['dependencies', if (withDev) 'dev_dependencies']) {
      final deps = yaml[section];
      if (deps is! YamlMap) continue;
      for (final spec in deps.values) {
        final path = spec is YamlMap ? spec['path'] : null;
        if (path is! String) continue;
        final target = p.normalize(p.join(dir, path));
        if (!File(p.join(target, 'pubspec.yaml')).existsSync()) {
          throw StateError(
            '${p.join(dir, 'pubspec.yaml')} declares a path dependency on '
            '$target, which has no pubspec.yaml.',
          );
        }
        targets.add(target);
      }
    }
    return targets;
  }

  /// `tom_core_agentic`'s directory — the package that carries the AI server
  /// the desktop build stages and installs (its `agent_sdk.dart`): the
  /// `path:` dependency `tom_webwork_ai` declares on it, or, when it takes the
  /// package from pub.dev (Tom Core by version), the workspace's clone
  /// `tom_ai/core_extension/tom_core_agentic`, which must be at the version
  /// `tom_webwork_ai`'s lock resolves.
  ///
  /// Why not the pub cache: the CI runs the package's installer and its
  /// payload tests in this directory, which writes into it.
  String agentSdkDir() {
    const package = 'tom_webwork_ai';
    const dependency = 'tom_core_agentic';
    if (_declaresPathDependency(package, dependency)) {
      return _pathDependencyDir(package, dependency);
    }
    final root = workspaceRoot ?? p.dirname(p.normalize(repoRoot));
    final clone = p.join(root, 'tom_ai', 'core_extension', dependency);
    final pubspec = File(p.join(clone, 'pubspec.yaml'));
    if (!pubspec.existsSync()) {
      throw StateError(
        '$package takes $dependency from pub.dev, and the workspace has no '
        'clone of it at $clone.',
      );
    }
    final cloneVersion =
        (loadYaml(pubspec.readAsStringSync()) as YamlMap)['version'];
    final locked = _lockedVersion(this.package(package).directory, dependency);
    if (locked != cloneVersion) {
      throw StateError(
        '$package resolves $dependency $locked, and the clone at $clone is '
        '$cloneVersion: run `pub get` in $package, or check out the release.',
      );
    }
    return clone;
  }

  bool _declaresPathDependency(String package, String dependency) {
    final dir = this.package(package).directory;
    final yaml = loadYaml(File(p.join(dir, 'pubspec.yaml')).readAsStringSync());
    final dependencies = yaml is YamlMap ? yaml['dependencies'] : null;
    final spec = dependencies is YamlMap ? dependencies[dependency] : null;
    return spec is YamlMap && spec['path'] is String;
  }

  /// The version of [dependency] the lock of the package at [dir] resolves.
  String? _lockedVersion(String dir, String dependency) {
    final lock = File(p.join(dir, 'pubspec.lock'));
    if (!lock.existsSync()) return null;
    final packages = (loadYaml(lock.readAsStringSync()) as YamlMap)['packages'];
    final entry = packages is YamlMap ? packages[dependency] : null;
    return entry is YamlMap ? entry['version'] as String? : null;
  }

  /// The directory of [dependency], read from the `path:` dependency the
  /// package [package] of this repository (or the libraries') declares on it.
  String _pathDependencyDir(String package, String dependency) {
    // The witness is read from this repository only: the libraries' root is
    // found through it.
    final dir = package == librariesWitness
        ? p.join(repoRoot, package)
        : this.package(package).directory;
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
  String _forgeRepoDir() => p.dirname(_forgeCoreDir());

  /// Every Forge package of the Forge repository (directories with a pubspec;
  /// Webwork's own libraries there are [discoverPackages]').
  List<CiPackage> forgePackages() {
    final forge = _forgeRepoDir();
    return [
      for (final entity in Directory(
        forge,
      ).listSync()..sort((a, b) => a.path.compareTo(b.path)))
        if (entity is Directory &&
            !p.basename(entity.path).startsWith('tom_webwork_') &&
            File(p.join(entity.path, 'pubspec.yaml')).existsSync())
          CiPackage(
            name: p.basename(entity.path),
            directory: entity.path,
            isFlutter: ciIsFlutterPackage(entity.path),
          ),
    ];
  }

  /// The workspace lock every flutter-invoking session takes: `TOM_FLUTTER_LOCK`
  /// when set, else `<workspace>/ztmp/flutter.lock`, else (repository checked
  /// out on its own) `<repo>/ztmp/flutter.lock`.
  String flutterLockPath({Map<String, String>? environment}) =>
      ciFlutterLockPath(
        repositoryRoot: repoRoot,
        workspaceRoot: workspaceRoot,
        environment: environment,
      );

  /// The UI tags [pkg]'s suite uses — those of [webworkCiUiTags] that some
  /// test file under its `test/` declares in an `@Tags([...])` annotation.
  /// Empty for a package with no such tests.
  List<String> uiTagsOf(CiPackage pkg) =>
      ciTestTagsOf(pkg.directory, webworkCiUiTags);

  /// Every package whose suite has UI tests, with the tags it uses.
  Map<CiPackage, List<String>> uiPackages() => {
    for (final pkg in discoverPackages())
      if (uiTagsOf(pkg) case final tags when tags.isNotEmpty) pkg: tags,
  };

  CiPackage _package(String name, String dir) =>
      CiPackage(name: name, directory: dir, isFlutter: ciIsFlutterPackage(dir));
}
