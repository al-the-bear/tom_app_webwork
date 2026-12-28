/// This application's own texts (the workspace guideline i18n.md, and
/// `app_webwork/_agent_guidelines/i18n.md` § Scopes): its file
/// `lib/resources/tom_webwork_mobile_en.json`, mounted under the package
/// name, read under that top-level scope whatever scope the caller is in.
library;

import 'package:tom_core_kernel_base/tom_core_kernel_base.dart' show TomTexts;
export 'package:tom_core_kernel_base/tom_core_kernel_base.dart' show TomTexts;
import 'package:tom_webwork_ui/tom_webwork_ui.dart' show webworkPackageScope;

/// The scope this application's texts are mounted and read under.
const webworkMobilePackage = 'tom_webwork_mobile';

/// This application's texts, read in the build or when a message is built.
TomTexts webworkMobileTexts() =>
    TomTexts(webworkPackageScope(webworkMobilePackage));
