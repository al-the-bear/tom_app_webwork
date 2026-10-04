#ifndef RUNNER_WEBWORK_CLIPBOARD_WIN32_H_
#define RUNNER_WEBWORK_CLIPBOARD_WIN32_H_

#include <windows.h>

#include <cstdint>
#include <string>
#include <vector>

// Places both D5 §7 flavors on the clipboard in one act: `cf_html` under
// "HTML Format" and `text_utf8` under CF_UNICODETEXT.
//
// `cf_html` is a complete CF_HTML payload — descriptor and document — built
// and tested on the Dart side, where its byte offsets can be checked without
// a clipboard. It is placed as the bytes it is.
//
// One open-empty-set-set-close, because a clipboard is last-writer-wins: two
// acts would leave only the second. Returns true only when both formats were
// accepted AND are both on the clipboard when it is looked at again.
//
// This file names no Flutter type.
bool WebworkClipboardPlace(HWND owner,
                           const std::vector<uint8_t>& cf_html,
                           const std::string& text_utf8);

#endif  // RUNNER_WEBWORK_CLIPBOARD_WIN32_H_
