// GENERATED — do not edit. Produced by tom_dart_editor_bundler.
import 'package:tom_dart_analysis/tom_dart_analysis.dart';

abstract final class SummaryScopes {
  static const webworkScript = 'webwork-script';

  /// Loads + parses every bundle once and registers it by name. Idempotent.
  static Future<void> initialize() async {
    await SummaryScopeRegistry.instance.register(
      const SummaryScopeAsset(
        name: webworkScript,
        sdkSummaryAsset: 'assets/summaries/sdk_summary.sum',
        packageSummaryAsset: 'assets/summaries/webwork-script/packages.sum',
        implicitImports: ['package:webwork/webwork.dart'],
        allowedPackagePrefixes: ['package:webwork/'],
      ),
    );
  }
}
