import 'package:tom_core_storage/tom_core_storage.dart';

/// Copies the bundle [from] holds into the empty medium [to], every file byte
/// for byte (format spec §5.4, §9.2) — the directory ↔ ZIP conversion.
///
/// A repackaging, **not a save**: no fragment is decoded or re-encoded, the
/// manifest is copied as it stands (so neither `version` nor `formatVersion`
/// moves), `.history/` and `assets/` go across unchanged, and nothing is
/// snapshotted. Two refusals, both [StateError]s raised before anything is
/// written: a source with no `webwork.yaml` manifest is not a bundle, and a
/// non-empty target would keep files the source does not hold, so the result
/// would not be the same tree.
Future<void> webworkRepackageBundle(TomBundleMedium from, TomBundleMedium to) async {
  final files = await from.listFiles();
  if (!files.contains(_manifestFileName)) {
    throw StateError(
        'Not a Webwork bundle: no $_manifestFileName to repackage');
  }
  final existing = await to.listFiles();
  if (existing.isNotEmpty) {
    throw StateError('Repackaging needs an empty target; it already holds '
        '${existing.length} file(s), starting with ${existing.first}');
  }
  for (final path in files) {
    await to.writeBytes(path, await from.readBytes(path));
  }
}

/// `WebworkBundleStore.manifestFileName`, restated so this file keeps no
/// import on the store.
const _manifestFileName = 'webwork.yaml';
