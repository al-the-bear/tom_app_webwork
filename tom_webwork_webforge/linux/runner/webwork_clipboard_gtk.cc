#include "webwork_clipboard_gtk.h"

#include <cstring>

namespace {

// What the clipboard is serving, owned by the clipboard until it is cleared.
struct Flavors {
  GBytes* html;
  gchar* text;
};

enum { kHtml = 0, kText = 1 };

void Serve(GtkClipboard*, GtkSelectionData* selection, guint info,
           gpointer user_data) {
  Flavors* flavors = static_cast<Flavors*>(user_data);
  if (info == kHtml) {
    gsize length = 0;
    const guchar* bytes =
        static_cast<const guchar*>(g_bytes_get_data(flavors->html, &length));
    gtk_selection_data_set(selection, gtk_selection_data_get_target(selection),
                           8, bytes, static_cast<gint>(length));
    return;
  }
  // GTK converts to whichever text target was asked for.
  gtk_selection_data_set_text(selection, flavors->text, -1);
}

void Release(GtkClipboard*, gpointer user_data) {
  Flavors* flavors = static_cast<Flavors*>(user_data);
  g_bytes_unref(flavors->html);
  g_free(flavors->text);
  g_free(flavors);
}

}  // namespace

gboolean webwork_clipboard_place(const guint8* html,
                                 gsize html_length,
                                 const gchar* text) {
  GtkTargetList* list = gtk_target_list_new(nullptr, 0);
  gtk_target_list_add(list, gdk_atom_intern_static_string("text/html"), 0,
                      kHtml);
  // Every target a plain-text paste may ask for (UTF8_STRING, TEXT, STRING,
  // text/plain and its charset form), so an editor that takes no HTML still
  // gets the text.
  gtk_target_list_add_text_targets(list, kText);

  gint count = 0;
  GtkTargetEntry* targets = gtk_target_table_new_from_list(list, &count);

  Flavors* flavors = g_new0(Flavors, 1);
  flavors->html = g_bytes_new(html, html_length);
  flavors->text = g_strdup(text);

  GtkClipboard* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  gboolean placed = gtk_clipboard_set_with_data(clipboard, targets, count,
                                                Serve, Release, flavors);
  if (placed) {
    // Lets a clipboard manager keep both flavors after the app exits.
    gtk_clipboard_set_can_store(clipboard, targets, count);
  } else {
    Release(clipboard, flavors);
  }

  gtk_target_table_free(targets, count);
  gtk_target_list_unref(list);
  return placed;
}
