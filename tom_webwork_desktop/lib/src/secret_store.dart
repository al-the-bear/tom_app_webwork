/// The D3 §1.4 platform secret store, as both desktop hosts bind it.
///
/// The store itself is `tom_credentials_ui`'s [TomPlatformSecretStore]; what is
/// Webwork's is the namespace its one entry lives under in the user's
/// keychain, which every Webwork build keeps so a device's settings key is
/// found again.
library;

import 'package:tom_credentials_ui/desktop.dart';

/// Webwork's namespace in the platform keychain.
const webworkSecretKeyPrefix = 'webwork.settingsKey.';

/// The platform keychain under Webwork's namespace.
const webworkPlatformSecretStore = TomPlatformSecretStore(
  keyPrefix: webworkSecretKeyPrefix,
);
