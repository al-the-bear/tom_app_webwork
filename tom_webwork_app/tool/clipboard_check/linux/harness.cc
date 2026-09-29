// Drives webwork_clipboard_place against a real X server (woneprpd23).
#include <gtk/gtk.h>
#include <cstdio>
#include <cstring>
#include "webwork_clipboard_gtk.h"

int main(int argc, char** argv) {
  gtk_init(&argc, &argv);
  gchar* html = nullptr; gsize html_length = 0;
  gchar* text = nullptr;
  g_file_get_contents(argv[1], &html, &html_length, nullptr);
  g_file_get_contents(argv[2], &text, nullptr, nullptr);
  gboolean placed = webwork_clipboard_place(
      reinterpret_cast<const guint8*>(html), html_length, text);
  std::printf("placed=%d\n", placed);
  std::fflush(stdout);
  if (!placed) return 1;
  gtk_main();  // serve until killed
  return 0;
}
