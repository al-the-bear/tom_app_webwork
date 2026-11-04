#ifndef RUNNER_WEBWORK_CLIPBOARD_GTK_H_
#define RUNNER_WEBWORK_CLIPBOARD_GTK_H_

#include <gtk/gtk.h>

G_BEGIN_DECLS

// Places both D5 §7 flavors on the clipboard in one act: `html` (UTF-8 bytes)
// as `text/html`, and `text` (UTF-8) under every plain-text target.
//
// One owner offering several targets, which is what "both flavors always"
// needs: a clipboard is last-writer-wins, so two placements would leave only
// the second. Returns FALSE when GTK refused the ownership.
//
// This file names no Flutter type, so that it can be compiled and driven on
// its own against a real X server.
gboolean webwork_clipboard_place(const guint8* html,
                                 gsize html_length,
                                 const gchar* text);

G_END_DECLS

#endif  // RUNNER_WEBWORK_CLIPBOARD_GTK_H_
