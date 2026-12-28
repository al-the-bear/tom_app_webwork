# Changelog

## Unreleased

- The `:mobile` stage (webwork 10_woneb1): the release builds of the
  phone and tablet root `tom_webwork_mobile`, iOS (unsigned, on a macOS host)
  and the Android APK, each checked for its output.
- The woneqrc9 test (`test/woneqrc9_unreferenced_exports_test.dart`) is
  removed: it ran the unreferenced-export audit a second time beside the
  `:seams` stage's `buildkit :unreferenced`, whose exit code is the verdict
  (nothing unreferenced or stale, a reason on every allowlist entry, a scan
  that checked something), and the audit's own tests are `tom_build_kit`'s.
  Webwork keeps only its configuration, the `unreferenced:` section of
  `tom_webwork_core/buildkit.yaml` (the user's decision, webwork
  tomcorehosted1).

## 0.4.1

- THIRDPARTY-APPS-2 checks that the roots were read by `tom_forge_suite` (Webforge's Forge, since it took Forge as a library), and `THIRD_PARTY.md` lists `tom_forge_kit`, which Webforge declares (webwork unrefexports1).
- The unreferenced-export audit's test (`test/woneqrc9_unreferenced_exports_test.dart`)
  moved here from `tom_webwork_core`, and the `:seams` stage runs
  `buildkit :unreferenced` from here, pointed at core: `tom_build_kit` takes
  Tom Core from pub.dev while the Webwork libraries take it by path, so only
  this package's graph can hold it (webwork 05d_woneb17). Dev dependencies
  `tom_build_kit` and `tom_test_support`.

## 0.4.0

- Licensed under the BSD 3-Clause License, like the rest of the Tom
  workspace (kpass3). Webwork was GPL-3.0-or-later only because it used
  `tom_kdbx_store`, which used AuthPass's `kdbx`; the store is BSD-3 over
  `tom_kpasslib` (MIT) now.
