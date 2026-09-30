/// The browser half of `unload_guard.dart`.
library;

import 'dart:js_interop';

import 'package:web/web.dart' as web;

void Function() installUnloadGuardImpl(bool Function() atRisk) {
  final listener = ((web.Event event) {
    if (!atRisk()) return;
    // Both, because engines disagree about which one raises the prompt:
    // current ones honour `preventDefault`, older ones need `returnValue`.
    event.preventDefault();
    (event as web.BeforeUnloadEvent).returnValue = '';
  }).toJS;
  web.window.addEventListener('beforeunload', listener);
  return () => web.window.removeEventListener('beforeunload', listener);
}
