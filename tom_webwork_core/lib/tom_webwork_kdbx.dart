/// Webwork's KDBX binding: the `.webwork.kdbx` document layout over
/// `tom_kdbx_store`'s record store, the encrypted collaboration sidecar, and
/// Webwork's settings groups over its settings container (`tom_kdbx_store`'s
/// own KDBX types, over `tom_kpasslib`).
///
/// This is the **only** core entry point that reaches the KDBX layer —
/// importing `package:tom_webwork_core/tom_webwork_core.dart` alone keeps a
/// consumer on the plaintext path, KDBX-free. The KDBX key provider, the settings
/// container and store and the key, token, location and identity groups are
/// `tom_kdbx_store`'s, imported from there.
library;

export 'src/kdbx/kdbx_collaboration_store.dart';
export 'src/kdbx/kdbx_container_codec.dart';
export 'src/kdbx/kdbx_document_codec.dart';
export 'src/kdbx/kdbx_store.dart';
export 'src/kdbx/settings_groups.dart';
