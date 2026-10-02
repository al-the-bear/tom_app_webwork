/// The off-web half of [openBrowserMedium]'s conditional import.
///
/// Reached only where there is no browser: a `flutter test` of this package on
/// the VM. An in-memory medium is the honest stand-in — not a degraded version
/// of IndexedDB but the accurate answer to "what durable browser storage
/// does this process have", which is none.
library;

import 'package:tom_webwork_core/tom_webwork_core.dart';

WebworkBundleMedium openBrowserMediumImpl(String namespace) => WebworkMemoryBundleMedium();
