/// The names Webwork's encrypted settings container is stored under.
library;

/// Webwork's prefix for the names its settings container stores — markers,
/// the fragment field, the key-file field (`webwork.settings`,
/// `webwork.content`, `webwork.keyFile`).
///
/// Every container a Webwork build has written carries these names, which is
/// why the prefix is Webwork's to state and `tom_kdbx_store` takes it as an
/// argument.
const webworkSettingsNamespace = 'webwork';

/// The conventional file name of the settings container (D3 §1.1).
const webworkSettingsFileName = 'settings.webwork.kdbx';
