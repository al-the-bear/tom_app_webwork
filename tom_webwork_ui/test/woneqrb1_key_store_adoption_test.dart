/// woneqrb1 — a key remembered before the settings container has opened is
/// carried into its `keys` group when the controller moves onto it.
///
/// The controller starts on an in-session store and moves onto the
/// container's store once the D3 §1.4 bootstrap has opened it. A plain
/// replacement dropped whatever the session store held in between — a
/// prompt's "remember" ticked in the first seconds after launch opened the
/// document for the session and was gone at the next one. `adoptStore` is the
/// replacement that carries.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _early = WebworkKeyMaterial(passphrase: 'typed before the container');
const _onFile = WebworkKeyMaterial(passphrase: 'already in the container');
const _other = WebworkKeyMaterial(passphrase: 'somebody else\'s file');

WebworkKeyController _controller() => WebworkKeyController(
      provider: WebworkMemoryKeyRegistry(),
      store: WebworkInMemoryKeyStore(),
    );

void main() {
  test('WONEQRB1-K1: the session store\'s override and defaults are written '
      'into the adopted store, and the registries are hydrated from it '
      '[1005]', () async {
    final keys = _controller();
    await keys.registerOverride('/docs/vault.webwork.kdbx', _early);
    await keys.setDefaultKey(_onFile);
    await keys.setCollaborationDefaultKey(_other);

    final container = WebworkInMemoryKeyStore();
    await keys.adoptStore(container);

    expect(keys.store, same(container));
    expect(await container.loadOverrides(),
        {'/docs/vault.webwork.kdbx': _early});
    expect(await container.loadDefaultKey(), _onFile);
    expect(await container.loadCollaborationDefaultKey(), _other);
    expect(
      keys.provider.hasOverrideFor('/docs/vault.webwork.kdbx'),
      isTrue,
      reason: 'hydrated from the adopted store',
    );
    expect(keys.provider.hasDefault, isTrue);
    expect(keys.collaborationProvider.hasDefault, isTrue);
  });

  test('WONEQRB1-K2: what the session holds wins for the same locator; what '
      'it does not hold is left as the container has it [1005]', () async {
    final keys = _controller();
    await keys.registerOverride('/docs/vault.webwork.kdbx', _early);

    final container = WebworkInMemoryKeyStore();
    await container.saveOverride('/docs/vault.webwork.kdbx', _onFile);
    await container.saveOverride('/docs/other.webwork.kdbx', _other);
    await container.saveDefaultKey(_onFile);
    await keys.adoptStore(container);

    expect(await container.loadOverrides(), {
      '/docs/vault.webwork.kdbx': _early,
      '/docs/other.webwork.kdbx': _other,
    });
    expect(await container.loadDefaultKey(), _onFile,
        reason: 'the session set no default, so the container\'s stands');
    expect(keys.provider.hasOverrideFor('/docs/other.webwork.kdbx'), isTrue);
    expect(keys.provider.hasOverrideFor('/docs/vault.webwork.kdbx'), isTrue);
  });

  test('WONEQRB1-K3: a session that remembered nothing writes nothing — the '
      'adoption is a hydrate [1005]', () async {
    final keys = _controller();
    final container = _CountingKeyStore();
    await container.saveOverride('/docs/other.webwork.kdbx', _other);
    container.writes = 0;

    await keys.adoptStore(container);

    expect(container.writes, 0);
    expect(keys.provider.hasOverrideFor('/docs/other.webwork.kdbx'), isTrue);
  });
}

class _CountingKeyStore extends WebworkInMemoryKeyStore {
  int writes = 0;

  @override
  Future<void> saveDefaultKey(WebworkKeyMaterial? material) {
    writes++;
    return super.saveDefaultKey(material);
  }

  @override
  Future<void> saveCollaborationDefaultKey(WebworkKeyMaterial? material) {
    writes++;
    return super.saveCollaborationDefaultKey(material);
  }

  @override
  Future<void> saveOverride(String locator, WebworkKeyMaterial material) {
    writes++;
    return super.saveOverride(locator, material);
  }
}
