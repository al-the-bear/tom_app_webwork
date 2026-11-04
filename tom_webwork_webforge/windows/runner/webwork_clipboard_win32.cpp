#include "webwork_clipboard_win32.h"

#include <cstring>

namespace {

// Another program may hold the clipboard for a moment; it is asked for a few
// times rather than once.
bool OpenWithRetry(HWND owner) {
  for (int attempt = 0; attempt < 10; ++attempt) {
    if (::OpenClipboard(owner)) return true;
    ::Sleep(20);
  }
  return false;
}

// Hands `size` bytes of `data` to the clipboard under `format`. The system
// owns the memory once it has accepted it; until then it is ours to free.
bool Set(UINT format, const void* data, size_t size) {
  HGLOBAL memory = ::GlobalAlloc(GMEM_MOVEABLE, size);
  if (memory == nullptr) return false;
  void* target = ::GlobalLock(memory);
  if (target == nullptr) {
    ::GlobalFree(memory);
    return false;
  }
  std::memcpy(target, data, size);
  ::GlobalUnlock(memory);
  if (::SetClipboardData(format, memory) == nullptr) {
    ::GlobalFree(memory);
    return false;
  }
  return true;
}

std::wstring Utf16(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  int length = ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                                     static_cast<int>(utf8.size()), nullptr, 0);
  std::wstring wide(static_cast<size_t>(length), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                        static_cast<int>(utf8.size()), wide.data(), length);
  return wide;
}

}  // namespace

bool WebworkClipboardPlace(HWND owner,
                           const std::vector<uint8_t>& cf_html,
                           const std::string& text_utf8) {
  const UINT html_format = ::RegisterClipboardFormatW(L"HTML Format");
  if (html_format == 0) return false;

  if (!OpenWithRetry(owner)) return false;
  bool placed = false;
  if (::EmptyClipboard()) {
    // Both formats are NUL-terminated on the clipboard: CF_UNICODETEXT by
    // definition, and CF_HTML by convention of every reader.
    const std::wstring text = Utf16(text_utf8);
    std::vector<uint8_t> html(cf_html);
    html.push_back(0);
    placed = Set(CF_UNICODETEXT, text.c_str(),
                 (text.size() + 1) * sizeof(wchar_t)) &&
             Set(html_format, html.data(), html.size());
    if (!placed) {
      // Never one flavor where two were promised and the caller is told
      // "both": the clipboard is emptied and the caller places the plain one.
      ::EmptyClipboard();
    }
  }
  ::CloseClipboard();
  if (!placed) return false;

  // Looked at again, from outside the act that placed them.
  return ::IsClipboardFormatAvailable(CF_UNICODETEXT) != 0 &&
         ::IsClipboardFormatAvailable(html_format) != 0;
}
