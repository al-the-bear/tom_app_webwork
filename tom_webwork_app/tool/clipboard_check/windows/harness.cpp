// Drives WebworkClipboardPlace and reads the clipboard back (woneprpd23).
#include <windows.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iterator>
#include <string>
#include <vector>
#include "webwork_clipboard_win32.h"

static std::vector<uint8_t> ReadAll(const char* path) {
  std::ifstream in(path, std::ios::binary);
  return std::vector<uint8_t>((std::istreambuf_iterator<char>(in)),
                              std::istreambuf_iterator<char>());
}

int main(int, char** argv) {
  std::vector<uint8_t> html = ReadAll(argv[1]);
  std::vector<uint8_t> text_bytes = ReadAll(argv[2]);
  std::string text(text_bytes.begin(), text_bytes.end());

  bool placed = WebworkClipboardPlace(nullptr, html, text);
  std::printf("placed=%d\n", placed ? 1 : 0);

  // Read back, the way another program would.
  UINT format = RegisterClipboardFormatW(L"HTML Format");
  if (!OpenClipboard(nullptr)) { std::printf("reopen failed\n"); return 2; }
  std::printf("formats:");
  for (UINT f = EnumClipboardFormats(0); f != 0; f = EnumClipboardFormats(f)) {
    char name[128] = {0};
    if (GetClipboardFormatNameA(f, name, sizeof(name)) > 0) std::printf(" [%s]", name);
    else std::printf(" [#%u]", f);
  }
  std::printf("\n");
  HANDLE h = GetClipboardData(format);
  if (h != nullptr) {
    const char* p = static_cast<const char*>(GlobalLock(h));
    size_t n = std::strlen(p);
    std::ofstream out(argv[3], std::ios::binary);
    out.write(p, static_cast<std::streamsize>(n));
    std::printf("html bytes read back=%zu placed=%zu\n", n, html.size());
    GlobalUnlock(h);
  }
  HANDLE t = GetClipboardData(CF_UNICODETEXT);
  if (t != nullptr) {
    const wchar_t* w = static_cast<const wchar_t*>(GlobalLock(t));
    int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, nullptr, 0, nullptr, nullptr);
    std::string utf8(static_cast<size_t>(n), '\0');
    WideCharToMultiByte(CP_UTF8, 0, w, -1, utf8.data(), n, nullptr, nullptr);
    utf8.resize(static_cast<size_t>(n - 1));
    std::ofstream out(argv[4], std::ios::binary);
    out.write(utf8.data(), static_cast<std::streamsize>(utf8.size()));
    GlobalUnlock(t);
  }
  CloseClipboard();
  std::fflush(stdout);
  Sleep(static_cast<DWORD>(atoi(argv[5])) * 1000);  // let X read it
  return placed ? 0 : 1;
}
