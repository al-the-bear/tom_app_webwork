/// The storage a settings container sits on when its caller names none.
///
/// Chosen by platform, so [WebworkAppSettings] itself imports no `dart:io`
/// and the browser root can link it: where `dart:io` exists this is the
/// local filesystem — the desktop hosts' D3 §1.1 default — and anywhere else
/// a caller must say where the container lives.
library;

export 'default_storage_stub.dart'
    if (dart.library.io) 'default_storage_io.dart';
