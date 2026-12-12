// Celestine Client's Linux launcher: becomes final-window when WebKitGTK 4.1 is installed,
// otherwise names the package to install. execv keeps this pid, the one the
// updater waits on (FINAL_SHELL_PID).
#include <dlfcn.h>
#include <errno.h>
#include <gtk/gtk.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#define TITLE "Celestine Client needs WebKitGTK 4.1"
#define DETAIL "(version 2.40 or newer)\n\n"                                   \
               "Install it with your package manager, then open Celestine Client again.\n\n" \
               "Debian/Ubuntu: libwebkit2gtk-4.1-0\n"                         \
               "Fedora: webkit2gtk4.1\n"                                      \
               "Arch: webkit2gtk-4.1"

int main(int argc, char **argv) {
  char path[PATH_MAX];
  ssize_t n = readlink("/proc/self/exe", path, sizeof path - 16);   // room for "/final-window"
  if (n < 0) { perror("/proc/self/exe"); return 1; }
  path[n] = '\0';
  strcpy(strrchr(path, '/'), "/final-window");

  void *webkit = dlopen("libwebkit2gtk-4.1.so.0", RTLD_LAZY);
  // 2.36 and 2.38 lack evaluate_javascript, and final-window would die on the missing symbol.
  if (webkit && dlsym(webkit, "webkit_web_view_evaluate_javascript")) {
    dlclose(webkit);
    execv(path, argv);
    fprintf(stderr, "cannot start %s: %s\n", path, strerror(errno));
    return 1;
  }

  fputs(TITLE "\n\n" DETAIL "\n", stderr);
  if (!gtk_init_check(&argc, &argv)) return 1;   // no display: stderr is all there is
  GtkWidget *d = gtk_message_dialog_new(NULL, 0, GTK_MESSAGE_ERROR, GTK_BUTTONS_CLOSE, "%s", TITLE);
  gtk_message_dialog_format_secondary_text(GTK_MESSAGE_DIALOG(d), "%s", DETAIL);
  gtk_window_set_title(GTK_WINDOW(d), "Celestine Client");
  for (int i = 1; i < argc; i++)
    if (!strcmp(argv[i], "--smoke")) return 1;   // CI: the dialog built; don't wait for a click
  gtk_dialog_run(GTK_DIALOG(d));
  return 1;
}
