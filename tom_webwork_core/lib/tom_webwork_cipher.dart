/// The cache-encryption entry point (D3 §3.2).
///
/// Separate from the default barrel because it links a cipher implementation
/// (`pointycastle`). The port it implements, `WebworkCacheCipher`, and the
/// cache it serves are in `tom_webwork_core.dart`; a build that keeps its
/// cache unsealed imports nothing from here.
library;

export 'src/cipher/aes_gcm_cache_cipher.dart';
