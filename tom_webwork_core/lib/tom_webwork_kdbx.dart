/// Webwork KDBX container serialization (`.webwork.kdbx`, AuthPass on-disk
/// format via `package:kdbx`, GPL-3.0).
///
/// This is the **only** library entry point that pulls in `kdbx` — importing
/// `package:tom_webwork_core/tom_webwork_core.dart` alone keeps a consumer on the
/// plaintext path, kdbx-free.
library;

// `MergeContext` is deliberately absent: mode b has no container-level merge to
// report a context for. Two divergent `.webwork.kdbx` copies reconcile through
// the one D1 §8.3 contract, `webworkMergeDocuments`, exactly as two bundles do — see
// the note at the foot of `WebworkKdbxStore`.
// `PlainValue` and `KdbxKey` are exported alongside `ProtectedValue` because
// the D3 §1.2 groups distinguish the two: a token or a key is a protected
// value, a key-file *locator* or a display name is not, and a consumer outside
// this package cannot state that distinction without naming both types.
//
// `KdbxEntry` and `KdbxKeyCommon` are exported for the same reason one level
// down. A D3 §1.2 group is *made of* entries — the `locations` and `tokens`
// groups are per-entity entries keyed by URL and by Title — so a consumer that
// wants to say what the container now holds has to name the entry type and the
// canonical field names. Without them the only way to assert against a stored
// group is to depend on `kdbx` directly, which is the supply-chain duplication
// `wonecodeprp5` forbids: the curated list is what makes the single dependency
// survivable, so it grows when a legitimate consumer needs a type, rather than
// the consumer reaching past it.
export 'package:kdbx/kdbx.dart'
    show
        Credentials,
        KdbxEntry,
        KdbxFile,
        KdbxFormat,
        KdbxInvalidKeyException,
        KdbxKey,
        KdbxKeyCommon,
        PlainValue,
        ProtectedValue;

export 'src/kdbx/kdbx_collaboration_store.dart';
export 'src/kdbx/kdbx_container_codec.dart';
export 'src/kdbx/kdbx_document_codec.dart';
export 'src/kdbx/kdbx_identity_store.dart';
export 'src/kdbx/kdbx_key_store.dart';
export 'src/kdbx/kdbx_location_store.dart';
export 'src/kdbx/kdbx_settings_store.dart';
export 'src/kdbx/kdbx_store.dart';
export 'src/kdbx/kdbx_token_store.dart';
export 'src/kdbx/key_credentials.dart';
export 'src/kdbx/key_provider.dart';
export 'src/kdbx/settings_bootstrap.dart';
export 'src/kdbx/settings_container.dart';
export 'src/kdbx/settings_groups.dart';
export 'src/kdbx/uuid_convert.dart';
