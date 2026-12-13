// Celestine Client's Linux window: a GtkWindow around a WebKitWebView, and the `cmm backend`
// process whose JSON lines it relays without reading them. Mirrors app/macos/CelestineClient.swift.
#include <gtk/gtk.h>
#include <webkit2/webkit2.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define APP_ID "com.sbrothers.adofai_mod_installer"   // the desktop entry's StartupWMClass

static gboolean smoke;
static gboolean loaded;            // the page has finished loading
static gboolean posted;            // --smoke: the page has sent its first request
static gboolean replied;           // --smoke: a backend line arrived after that
static gboolean running;           // the backend is alive
static GtkWidget *window;
static WebKitWebView *view;        // NULL once the window is gone
static GPtrArray *queued;          // JS held back until the page has loaded
static GSubprocess *backend;
static GOutputStream *to_backend;  // owned by backend
static char *web_prefix;           // "<web dir>/"

// Takes js.
static void run(char *js) {
  if (!view) { g_free(js); return; }
  if (!loaded) { g_ptr_array_add(queued, js); return; }
  webkit_web_view_evaluate_javascript(view, js, -1, NULL, NULL, NULL, NULL, NULL);
  g_free(js);
}

static void on_load(WebKitWebView *v, WebKitLoadEvent e, gpointer u) {
  if (e != WEBKIT_LOAD_FINISHED || loaded) return;
  loaded = TRUE;
  for (guint i = 0; i < queued->len; i++) run(g_ptr_array_index(queued, i));
  g_ptr_array_set_size(queued, 0);
  if (smoke && replied) exit(0);
}

static void on_line(GObject *src, GAsyncResult *res, gpointer u) {
  gsize n = 0;
  char *line = g_data_input_stream_read_line_finish(G_DATA_INPUT_STREAM(src), res, &n, NULL);
  if (!line) return;   // EOF or a read error
  if (n) {
    if (posted) replied = TRUE;   // a backend line after the first request: the reply
    run(g_strdup_printf("window.amm.receive(%s)", line));   // a JSON object is a JS literal
    if (smoke && replied && loaded) exit(0);
  }
  g_free(line);
  g_data_input_stream_read_line_async(G_DATA_INPUT_STREAM(src), G_PRIORITY_DEFAULT, NULL, on_line, NULL);
}

static gboolean ended(gpointer u) {
  if (!view) return G_SOURCE_REMOVE;   // the window closed first
  if (smoke) exit(1);                  // the backend must outlive the smoke test
  int code = g_subprocess_get_if_exited(backend) ? g_subprocess_get_exit_status(backend)
                                                 : g_subprocess_get_term_sig(backend);
  if (code == 0) gtk_main_quit();
  else run(g_strdup_printf("window.amm.backendDied(%d)", code));
  return G_SOURCE_REMOVE;
}

static void exited(GObject *src, GAsyncResult *res, gpointer u) {
  g_subprocess_wait_finish(G_SUBPROCESS(src), res, NULL);
  running = FALSE;
  g_timeout_add(200, ended, NULL);   // let the last stdout lines arrive first
}

static void start_backend(const char *dir) {
  const char *env = g_getenv("FINAL_AMM");
  g_autofree char *path = env ? g_strdup(env) : g_build_filename(dir, "final", NULL);
  g_autofree char *pid = g_strdup_printf("%d", (int)getpid());
  GSubprocessLauncher *l = g_subprocess_launcher_new(G_SUBPROCESS_FLAGS_STDIN_PIPE |
                                                     G_SUBPROCESS_FLAGS_STDOUT_PIPE);   // stderr inherited
  g_subprocess_launcher_setenv(l, "FINAL_SHELL_PID", pid, TRUE);
  GError *err = NULL;
  backend = g_subprocess_launcher_spawn(l, &err, path, "backend", NULL);
  g_object_unref(l);
  if (!backend) {
    g_printerr("cannot start %s: %s\n", path, err->message);
    g_error_free(err);
    if (smoke) exit(1);
    run(g_strdup("window.amm.backendDied(127)"));
    return;
  }
  running = TRUE;
  to_backend = g_subprocess_get_stdin_pipe(backend);
  GDataInputStream *out = g_data_input_stream_new(g_subprocess_get_stdout_pipe(backend));
  g_data_input_stream_read_line_async(out, G_PRIORITY_DEFAULT, NULL, on_line, NULL);
  g_object_unref(out);   // the pending read holds it
  g_subprocess_wait_async(backend, NULL, exited, NULL);
}

static void on_message(WebKitUserContentManager *m, WebKitJavascriptResult *r, gpointer u) {
  posted = TRUE;
  JSCValue *v = webkit_javascript_result_get_js_value(r);
  if (!running || !jsc_value_is_string(v)) return;
  g_autofree char *s = jsc_value_to_string(v);
  g_autofree char *line = g_strconcat(s, "\n", NULL);
  g_output_stream_write_all(to_backend, line, strlen(line), NULL, NULL, NULL);
}

// The window's, and the applications menu's, which shows icon.png beside this program. An update brings the blue one back.
static void set_icon(const char *name) {
  g_autofree char *file = g_strconcat(web_prefix, "icons/", name, ".png", NULL);
  g_autofree char *dir = g_path_get_dirname(web_prefix);   // …/web
  g_autofree char *app = g_path_get_dirname(dir);
  g_autofree char *icon = g_build_filename(app, "icon.png", NULL);
  g_autofree char *png = NULL;
  gsize size;
  if (!g_file_get_contents(file, &png, &size, NULL)) return;
  g_file_set_contents(icon, png, size, NULL);
  gtk_window_set_icon_from_file(GTK_WINDOW(window), file, NULL);
}

// What the page asks of the window itself. Hiding minimizes it, so it can still be reached. There is no focusGame: one
// app can't bring another's window forward on Wayland, and a new window comes up in front anyway.
static void on_shell(WebKitUserContentManager *m, WebKitJavascriptResult *r, gpointer u) {
  static gboolean hid;
  JSCValue *v = webkit_javascript_result_get_js_value(r);
  g_autofree char *what = jsc_value_to_string(v);
  if (!view) return;
  if (!strcmp(what, "hide")) {
    hid = TRUE;
    gtk_window_iconify(GTK_WINDOW(window));
  } else if (!strcmp(what, "show") && hid) {
    hid = FALSE;
    gtk_window_deiconify(GTK_WINDOW(window));
  } else if (!strcmp(what, "theme-system")) {
    gtk_settings_reset_property(gtk_settings_get_default(), "gtk-application-prefer-dark-theme");
  } else if (g_str_has_prefix(what, "theme-")) {   // a theme that is itself dark ("Adwaita-dark") stays dark
    g_object_set(gtk_settings_get_default(), "gtk-application-prefer-dark-theme", !strcmp(what, "theme-dark"), NULL);
  } else if (g_str_has_prefix(what, "icon-")) {
    set_icon(what + strlen("icon-"));
  }
}

// Anything outside the web dir (files, folders, steam://, https://) opens in its own app.
static gboolean on_policy(WebKitWebView *v, WebKitPolicyDecision *d, WebKitPolicyDecisionType t, gpointer u) {
  if (t != WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION && t != WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION)
    return FALSE;
  WebKitNavigationAction *a =
      webkit_navigation_policy_decision_get_navigation_action(WEBKIT_NAVIGATION_POLICY_DECISION(d));
  const char *uri = webkit_uri_request_get_uri(webkit_navigation_action_get_request(a));
  g_autofree char *path = g_filename_from_uri(uri, NULL, NULL);
  if (path && g_str_has_prefix(path, web_prefix)) {
    webkit_policy_decision_use(d);
    return TRUE;
  }
  GError *err = NULL;
  if (!gtk_show_uri_on_window(GTK_WINDOW(window), uri, GDK_CURRENT_TIME, &err)) {
    g_printerr("cannot open %s: %s\n", uri, err->message);
    g_error_free(err);
  }
  webkit_policy_decision_ignore(d);
  return TRUE;
}

static void on_destroy(GtkWidget *w, gpointer u) {
  view = NULL;
  gtk_main_quit();
}

static gboolean too_slow(gpointer u) { exit(1); }

int main(int argc, char **argv) {
  signal(SIGPIPE, SIG_IGN);
  for (int i = 1; i < argc; i++)
    if (!strcmp(argv[i], "--smoke")) smoke = TRUE;
  g_set_prgname(APP_ID);           // the Wayland app_id and the X11 WM_CLASS name
  gtk_init(&argc, &argv);
  gdk_set_program_class(APP_ID);   // the X11 WM_CLASS class; after gtk_init, which resets it

  g_autofree char *exe = g_file_read_link("/proc/self/exe", NULL);
  g_autofree char *dir = g_path_get_dirname(exe);
  g_autofree char *web = g_build_filename(dir, "web", NULL);
  g_autofree char *page = g_build_filename(web, "index.html", NULL);
  g_autofree char *uri = g_filename_to_uri(page, NULL, NULL);
  g_autofree char *icon = g_build_filename(dir, "icon.png", NULL);
  web_prefix = g_strconcat(web, "/", NULL);
  queued = g_ptr_array_new();

  window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  gtk_window_set_title(GTK_WINDOW(window), "Celestine Client");
  gtk_window_set_default_size(GTK_WINDOW(window), 1000, 720);
  gtk_window_set_position(GTK_WINDOW(window), GTK_WIN_POS_CENTER);
  gtk_window_set_icon_from_file(GTK_WINDOW(window), icon, NULL);
  g_signal_connect(window, "destroy", G_CALLBACK(on_destroy), NULL);

  view = WEBKIT_WEB_VIEW(webkit_web_view_new());
  gtk_widget_set_size_request(GTK_WIDGET(view), 800, 600);
  WebKitUserContentManager *ucm = webkit_web_view_get_user_content_manager(view);
  g_signal_connect(ucm, "script-message-received::amm", G_CALLBACK(on_message), NULL);
  webkit_user_content_manager_register_script_message_handler(ucm, "amm");
  g_signal_connect(ucm, "script-message-received::shell", G_CALLBACK(on_shell), NULL);
  webkit_user_content_manager_register_script_message_handler(ucm, "shell");
  g_signal_connect(view, "load-changed", G_CALLBACK(on_load), NULL);
  g_signal_connect(view, "decide-policy", G_CALLBACK(on_policy), NULL);
  // The page's Quit is window.close(); WebKit allows it while the history holds one page.
  g_signal_connect_swapped(view, "close", G_CALLBACK(gtk_widget_destroy), window);
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  gtk_widget_show_all(window);

  webkit_web_view_load_uri(view, uri);
  start_backend(dir);
  if (smoke) g_timeout_add_seconds(20, too_slow, NULL);
  gtk_main();

  if (running) {   // the window closed: let the backend see EOF and finish, briefly
    g_output_stream_close(to_backend, NULL, NULL);
    for (int i = 0; i < 20 && running; i++) {
      g_usleep(50000);
      while (g_main_context_iteration(NULL, FALSE)) {}
    }
    if (running) g_subprocess_force_exit(backend);
  }
  return 0;
}
