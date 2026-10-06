/// Webwork over a local filesystem: the `dart:io`-bound half of core.
///
/// A separate entry point for the same reason `tom_webwork_kdbx.dart` and
/// `tom_webwork_github.dart` are — it is the only one that pulls in `dart:io`,
/// and a library that imports `dart:io` does not link under dart2js at all.
/// Importing `package:tom_webwork_core/tom_webwork_core.dart` alone therefore
/// keeps a consumer on a **platform-neutral** path: the model, the codecs, the
/// merge engine, the sync engine, the storage port and the Node search all
/// compile for web.
///
/// This is not a portability nicety, it is D3 §5 spelled in code. The platform
/// matrix gives web **GitHub only** and states there is *no* local-FS backend
/// there — so on web the right outcome is that [WebworkLocalFileSystemStorage] is
/// absent, not that it is present and throws. A stub would turn a link-time
/// guarantee into a runtime surprise, and would be the "behavior fork per
/// platform" the same section forbids.
///
/// Which backends a build actually gets is therefore a **composition-root**
/// decision: `tom_webwork_app` (desktop) imports this and registers the local
/// filesystem alongside GitHub; a web root registers GitHub alone. Neither the
/// shell nor the core chooses.
library;

export 'src/ai/node_discovery_io.dart';
export 'src/diagnostics/file_diagnostics.dart';
export 'src/storage/local_storage.dart';
export 'src/store/bundle_repackage_io.dart';
export 'src/store/bundle_store_io.dart';
export 'src/store/directory_medium.dart';
