/// "Where is it?" — the D3 §1.2 location picker and, after it, each storage
/// tier's own way of naming a document or a place, for every root.
///
/// The tier steps used to be written once per host — the desktop root, the
/// Forge module and the browser root — each a `switch` over the tiers that
/// had to be extended in three places when a tier was added. They are here
/// once. A host supplies only what it alone can do: reach the file system
/// ([WebworkLocalPickers]), and refuse a repository it cannot reach
/// ([WebworkLocationSteps.remoteProblem]).
library;

import 'package:flutter/material.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../shell/dialogs.dart';
import 'git_locations.dart';
import 'github_locations.dart';

/// A host's file system, as the location steps need it. Null in a build
/// with none (the browser).
class WebworkLocalPickers {
  const WebworkLocalPickers({
    required this.directory,
    required this.containerFile,
    this.saveFile,
    required this.folderLocation,
    required this.parentFolder,
  });

  /// A folder, through the platform's directory dialog; null when cancelled.
  final Future<String?> Function({String? initialDirectory}) directory;

  /// A single-file container to open (`.webwork.zip`, `.webwork.kdbx`);
  /// null when cancelled.
  final Future<String?> Function({String? initialDirectory}) containerFile;

  /// Where to write a new single-file container; null when cancelled.
  ///
  /// Null for a host that creates no documents (Forge's: New and Save as are
  /// the Webwork app's there), which then never calls
  /// [WebworkLocationSteps.newWithin].
  final Future<String?> Function({
    required String suggestedName,
    String? initialDirectory,
  })?
  saveFile;

  /// A folder as a location, named by its own name.
  final TomStorageLocation Function(String folder) folderLocation;

  /// The folder a local document sits in.
  final String Function(String path) parentFolder;
}

/// The location picker and the tier steps behind it, for one host.
class WebworkLocationSteps {
  WebworkLocationSteps({
    required this.tiers,
    this.local,
    this.remoteProblem,
    this.note,
  }) : assert(
         local != null ||
             (!tiers.contains(WebworkStorageTier.localFolder) &&
                 !tiers.contains(WebworkStorageTier.localGit)),
         'a tier on this computer needs the host\'s file system',
       );

  /// The tiers the host reaches, in the order the picker lists them.
  final List<WebworkStorageTier> tiers;

  /// The host's file system; null when it has none.
  final WebworkLocalPickers? local;

  /// Why a git repository on a server cannot be reached from this host, or
  /// null — the browser cannot reach a server that sends no CORS headers.
  final String? Function(Uri repository)? remoteProblem;

  /// The host's one line about what it can carry, shown in each dialog.
  final String? note;

  /// The picker over [locations], with one "somewhere else" row per tier.
  Future<WebworkLocationPick?> pick(
    BuildContext context, {
    required List<TomStorageLocation> locations,
    required Future<bool> Function(BuildContext context, String locator)
    onForget,
  }) => showWebworkLocationPicker(
    context,
    locations: locations,
    onForget: onForget,
    tiers: tiers,
  );

  /// The document to open inside [pick]: the tier's dialog, starting at the
  /// picked place.
  Future<String?> openWithin(
    BuildContext context,
    WebworkLocationPick pick,
  ) async {
    final (tier, start) = _tierAndStart(pick);
    switch (tier) {
      case WebworkStorageTier.gitHub:
        return showWebworkGitHubLocatorDialog(
          context,
          title: 'Open a document from GitHub',
          initial: start == null ? 'github:' : '$start/',
          note: note,
        );
      case WebworkStorageTier.git:
        return showWebworkGitLocatorDialog(
          context,
          title: 'Open a document from a git repository',
          initial: start ?? '',
          remoteProblem: remoteProblem,
          note: note,
        );
      case WebworkStorageTier.localGit:
        final repository = await _localRepository(context, start);
        if (repository == null || !context.mounted) return null;
        return showWebworkGitLocatorDialog(
          context,
          title: 'Open a document from a git repository',
          initial: repository,
          fixedRepository: true,
          note: note,
        );
      case WebworkStorageTier.localFolder:
        final local = this.local!;
        // A file first (zip / kdbx); then a directory (a folder bundle).
        final file = await local.containerFile(initialDirectory: start);
        if (file != null) return file;
        return local.directory(initialDirectory: start);
    }
  }

  /// Where a new [format] document called [title] goes inside [pick], with
  /// its name and the format's extension filled in.
  Future<String?> newWithin(
    BuildContext context,
    WebworkLocationPick pick, {
    required WebworkDocumentFormat format,
    required String title,
    required String dialogTitle,
  }) async {
    final (tier, start) = _tierAndStart(pick);
    final name = '${webworkDocumentSlug(title)}${format.extension}';
    switch (tier) {
      case WebworkStorageTier.gitHub:
        return showWebworkGitHubLocatorDialog(
          context,
          title: dialogTitle,
          initial: '${start ?? 'github:owner/repo'}/$name',
          note: note,
        );
      case WebworkStorageTier.git:
        return showWebworkGitLocatorDialog(
          context,
          title: dialogTitle,
          initial: _inPlace(start ?? '${TomGitLocator.scheme}::', name),
          remoteProblem: remoteProblem,
          note: note,
        );
      case WebworkStorageTier.localGit:
        final repository = await _localRepository(context, start);
        if (repository == null || !context.mounted) return null;
        return showWebworkGitLocatorDialog(
          context,
          title: dialogTitle,
          initial: _inPlace(repository, name),
          fixedRepository: true,
          note: note,
        );
      case WebworkStorageTier.localFolder:
        final local = this.local!;
        if (format == WebworkDocumentFormat.folderBundle) {
          final dir = await local.directory(initialDirectory: start);
          return dir == null ? null : '$dir/$name';
        }
        final saveFile = local.saveFile;
        if (saveFile == null) {
          throw StateError('This host creates no documents on this computer');
        }
        return saveFile(suggestedName: name, initialDirectory: start);
    }
  }

  /// D4 §5 — the Settings area's Add: the picker without the registered
  /// places (one already registered is not one to add), then the tier's way
  /// of naming a place. With one tier there is no picker in front of it.
  Future<TomStorageLocation?> place(
    BuildContext context, {
    required Future<bool> Function(BuildContext context, String locator)
    onForget,
  }) async {
    final WebworkStorageTier tier;
    if (tiers.length == 1) {
      tier = tiers.single;
    } else {
      final pick = await this.pick(
        context,
        locations: const [],
        onForget: onForget,
      );
      if (pick is! WebworkPickElsewhere || !context.mounted) return null;
      tier = pick.tier;
    }
    switch (tier) {
      case WebworkStorageTier.gitHub:
        return showWebworkGitHubPlaceDialog(
          context,
          title: 'Add a GitHub repository',
          note: note,
        );
      case WebworkStorageTier.git:
        return showWebworkGitPlaceDialog(
          context,
          title: 'Add a git repository',
          remoteProblem: remoteProblem,
          note: note,
        );
      case WebworkStorageTier.localGit:
        final repository = await _localRepository(context, null);
        if (repository == null || !context.mounted) return null;
        return showWebworkGitPlaceDialog(
          context,
          title: 'Add a git repository',
          initial: repository,
          fixedRepository: true,
          note: note,
        );
      case WebworkStorageTier.localFolder:
        final local = this.local!;
        final folder = await local.directory();
        return folder == null ? null : local.folderLocation(folder);
    }
  }

  /// The location [locator]'s document registers: the folder it sits in, in
  /// its tier's terms. Null when there is none to register.
  TomStorageLocation? folderOf(String locator) =>
      switch (WebworkStorageTier.of(locator)) {
        WebworkStorageTier.gitHub => webworkGitHubFolderLocation(locator),
        WebworkStorageTier.git ||
        WebworkStorageTier.localGit => webworkGitFolderLocation(locator),
        WebworkStorageTier.localFolder => switch (local) {
          final local? => local.folderLocation(local.parentFolder(locator)),
          null => null,
        },
      };

  /// The repository in a folder on this computer: the picked place itself,
  /// or the folder the directory dialog answers, as a `git:file:` prefix.
  Future<String?> _localRepository(BuildContext context, String? start) async {
    if (start != null) return start;
    final folder = await local!.directory();
    if (folder == null) return null;
    return '${TomGitLocator.scheme}${Uri.directory(folder)}::';
  }

  static (WebworkStorageTier, String?) _tierAndStart(
    WebworkLocationPick pick,
  ) => switch (pick) {
    WebworkPickedLocation(:final locator) => (
      WebworkStorageTier.of(locator),
      locator,
    ),
    WebworkPickElsewhere(:final tier) => (tier, null),
  };

  /// [name] inside the `git:` place [place] names.
  static String _inPlace(String place, String name) =>
      webworkJoinLocator(place, name);
}
