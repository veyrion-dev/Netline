// Netline Linux desktop engine — see netline_engine.h for the rationale.
//
// Dart -> native methods (channel "netline/desktop_engine"):
//   createTab{id,url?} closeTab{id} setActiveTab{id} loadUrl{id,url}
//   goBack/goForward/reload/stop{id} setBounds{x,y,width,height,visible}
//   setZoom{id,zoom} find{id,query,forward} findStop{id}
//   setShield{enabled,domains[]} setProxy{uri} setKillSwitch{enabled}
//   evaluateJs{id,script}->String? toggleFullscreen{} printPage{id}
//   showInspector{id} clearBrowsingData{} allowTlsForHost{id}
//   getVersions{}->{webkit,gtk}
// Native -> Dart: invokeMethod("event", {type, id, ...}) with types
//   nav, title, loading, loadFinished, loadFailed, blocked, newTab,
//   download, tlsError, permissionDenied, shortcut, findResult.
//
// Shield on Linux = WebKit content filter (compiled domain blocklist +
// cosmetic CSS) + decide-policy blocking of non-main-frame navigations to
// blocklisted hosts. There are no Firefox extensions on Linux; the Dart
// UI says so honestly. Kill switch = policy block of every navigation
// (Dart additionally points the proxy at a dead loopback port).

#include "netline_engine.h"

#include <webkit2/webkit2.h>

#include <cmath>
#include <map>
#include <string>
#include <vector>

namespace {

struct Engine {
  GtkWindow* window = nullptr;
  GtkFixed* fixed = nullptr;
  FlView* view = nullptr;
  FlMethodChannel* channel = nullptr;
  std::map<int, GtkWidget*> tabs;  // id -> WebKitWebView
  int active_id = -1;
  // Last rectangle reported by Dart (logical px == GTK px here).
  int bounds_x = 0, bounds_y = 0, bounds_w = 0, bounds_h = 0;
  bool bounds_visible = false;
  bool shield = true;
  bool kill_switch = false;
  std::vector<std::string> block_domains;
  WebKitUserContentFilter* filter = nullptr;
  WebKitUserContentFilterStore* filter_store = nullptr;
  // Pending TLS error the user may explicitly allow once per host.
  GTlsCertificate* pending_tls_cert = nullptr;
  std::string pending_tls_host;
  int pending_tls_tab = -1;
};

Engine g;

// ---------------------------------------------------------------- helpers --

std::string Lower(std::string s) {
  for (char& c : s) c = g_ascii_tolower(c);
  return s;
}

std::string HostOf(const std::string& uri) {
  g_autoptr(GUri) parsed = g_uri_parse(uri.c_str(), G_URI_FLAGS_NONE, nullptr);
  if (!parsed) return "";
  const char* host = g_uri_get_host(parsed);
  return host ? Lower(host) : "";
}

bool HostBlocked(const std::string& host) {
  if (host.empty()) return false;
  for (const std::string& d : g.block_domains) {
    if (host == d || (host.size() > d.size() + 1 &&
                      host.compare(host.size() - d.size() - 1,
                                   std::string::npos, "." + d) == 0)) {
      return true;
    }
  }
  return false;
}

void SendEvent(FlValue* event) {
  if (g.channel) {
    fl_method_channel_invoke_method(g.channel, "event", event, nullptr,
                                    nullptr, nullptr);
  }
  fl_value_unref(event);
}

FlValue* MakeEvent(const char* type, int id) {
  FlValue* e = fl_value_new_map();
  fl_value_set_string_take(e, "type", fl_value_new_string(type));
  fl_value_set_string_take(e, "id", fl_value_new_int(id));
  return e;
}

void SetStr(FlValue* map, const char* key, const char* value) {
  fl_value_set_string_take(map, key,
                           fl_value_new_string(value ? value : ""));
}

int TabIdOf(GtkWidget* web_view) {
  return GPOINTER_TO_INT(g_object_get_data(G_OBJECT(web_view), "nl-tab-id"));
}

WebKitWebView* WebViewFor(int id) {
  auto it = g.tabs.find(id);
  return it == g.tabs.end() ? nullptr : WEBKIT_WEB_VIEW(it->second);
}

void ApplyBounds() {
  for (auto& kv : g.tabs) {
    GtkWidget* w = kv.second;
    if (kv.first == g.active_id && g.bounds_visible && g.bounds_w > 0 &&
        g.bounds_h > 0) {
      gtk_fixed_move(g.fixed, w, g.bounds_x, g.bounds_y);
      gtk_widget_set_size_request(w, g.bounds_w, g.bounds_h);
      gtk_widget_show(w);
    } else {
      gtk_widget_hide(w);
    }
  }
}

void SendNavState(WebKitWebView* view) {
  FlValue* e = MakeEvent("nav", TabIdOf(GTK_WIDGET(view)));
  SetStr(e, "url", webkit_web_view_get_uri(view));
  SetStr(e, "title", webkit_web_view_get_title(view));
  fl_value_set_string_take(
      e, "canBack",
      fl_value_new_bool(webkit_web_view_can_go_back(view)));
  fl_value_set_string_take(
      e, "canForward",
      fl_value_new_bool(webkit_web_view_can_go_forward(view)));
  fl_value_set_string_take(
      e, "loading", fl_value_new_bool(webkit_web_view_is_loading(view)));
  fl_value_set_string_take(
      e, "progress",
      fl_value_new_float(webkit_web_view_get_estimated_load_progress(view)));
  SendEvent(e);
}

// ------------------------------------------------------------- shield -----

const char* kCosmeticCss =
    ".adsbygoogle,ins.adsbygoogle,[id^='google_ads'],[class*='ad-banner'],"
    "[class*='advertisement'],[id*='taboola'],[class*='outbrain'],"
    ".trc_related_container,#cookie-banner,.cookie-consent{"
    "display:none!important}";

std::string BuildFilterJson() {
  std::string json = "[{\"trigger\":{\"url-filter\":\".*\",\"if-domain\":[";
  bool first = true;
  for (const std::string& d : g.block_domains) {
    if (!first) json += ",";
    first = false;
    json += "\"*" + d + "\"";
  }
  json += "]},\"action\":{\"type\":\"block\"}},"
          "{\"trigger\":{\"url-filter\":\".*\"},\"action\":{"
          "\"type\":\"css-display-none\",\"selector\":\"";
  json += kCosmeticCss;
  json += "\"}}]";
  return json;
}

void ApplyShieldToManager(WebKitUserContentManager* manager) {
  webkit_user_content_manager_remove_all_filters(manager);
  webkit_user_content_manager_remove_all_scripts(manager);
  if (!g.shield) return;
  if (g.filter) webkit_user_content_manager_add_filter(manager, g.filter);
  // Cosmetic script as a second layer (some pages inject ads after load).
  std::string js =
      "(function(){var s=document.createElement('style');"
      "s.textContent='" +
      std::string(kCosmeticCss) +
      "';(document.head||document.documentElement).appendChild(s);})()";
  WebKitUserScript* script = webkit_user_script_new(
      js.c_str(), WEBKIT_USER_CONTENT_INJECT_ALL_FRAMES,
      WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_END, nullptr, nullptr);
  webkit_user_content_manager_add_script(manager, script);
  webkit_user_script_unref(script);
}

void ApplyShieldToAllTabs() {
  for (auto& kv : g.tabs) {
    ApplyShieldToManager(
        webkit_web_view_get_user_content_manager(WEBKIT_WEB_VIEW(kv.second)));
  }
}

void OnFilterSaved(GObject* source, GAsyncResult* result, gpointer) {
  GError* error = nullptr;
  WebKitUserContentFilter* filter =
      webkit_user_content_filter_store_save_finish(
          WEBKIT_USER_CONTENT_FILTER_STORE(source), result, &error);
  if (filter) {
    if (g.filter) webkit_user_content_filter_unref(g.filter);
    g.filter = filter;
    ApplyShieldToAllTabs();
    FlValue* e = MakeEvent("shieldReady", -1);
    fl_value_set_string_take(e, "ok", fl_value_new_bool(true));
    SendEvent(e);
  } else {
    g_warning("Netline: content filter compile failed: %s",
              error ? error->message : "?");
    if (error) g_error_free(error);
    FlValue* e = MakeEvent("shieldReady", -1);
    fl_value_set_string_take(e, "ok", fl_value_new_bool(false));
    SendEvent(e);
  }
}

void CompileShieldFilter() {
  if (!g.filter_store) {
    g_autofree char* dir =
        g_build_filename(g_get_user_cache_dir(), "netline",
                         "content-filters", nullptr);
    g_mkdir_with_parents(dir, 0700);
    g.filter_store = webkit_user_content_filter_store_new(dir);
  }
  std::string json = BuildFilterJson();
  g_autoptr(GBytes) bytes = g_bytes_new(json.data(), json.size());
  webkit_user_content_filter_store_save(g.filter_store, "netline-shield",
                                        bytes, nullptr, OnFilterSaved,
                                        nullptr);
}

// ------------------------------------------------------------ downloads ---

void OnDownloadProgress(WebKitDownload* download, GParamSpec*, gpointer) {
  FlValue* e = MakeEvent("download", -1);
  SetStr(e, "state", "progress");
  WebKitURIRequest* req = webkit_download_get_request(download);
  SetStr(e, "url", req ? webkit_uri_request_get_uri(req) : "");
  const char* dest = webkit_download_get_destination(download);
  SetStr(e, "path", dest ? dest : "");
  fl_value_set_string_take(
      e, "progress",
      fl_value_new_float(webkit_download_get_estimated_progress(download)));
  SendEvent(e);
}

void OnDownloadFinished(WebKitDownload* download, gpointer) {
  FlValue* e = MakeEvent("download", -1);
  SetStr(e, "state", "finished");
  WebKitURIRequest* req = webkit_download_get_request(download);
  SetStr(e, "url", req ? webkit_uri_request_get_uri(req) : "");
  const char* dest = webkit_download_get_destination(download);
  SetStr(e, "path", dest ? dest : "");
  SendEvent(e);
}

gboolean OnDownloadDecideDestination(WebKitDownload* download,
                                     const gchar* suggested_filename,
                                     gpointer) {
  const char* downloads = g_get_user_special_dir(G_USER_DIRECTORY_DOWNLOAD);
  std::string dir = downloads ? downloads
                              : std::string(g_get_home_dir()) + "/Downloads";
  g_mkdir_with_parents(dir.c_str(), 0755);
  std::string name = suggested_filename && *suggested_filename
                         ? suggested_filename
                         : "download";
  // Never overwrite silently: append (1), (2), ...
  std::string path = dir + "/" + name;
  for (int i = 1; g_file_test(path.c_str(), G_FILE_TEST_EXISTS); i++) {
    path = dir + "/" + name + " (" + std::to_string(i) + ")";
  }
  webkit_download_set_destination(download, path.c_str());
  FlValue* e = MakeEvent("download", -1);
  SetStr(e, "state", "started");
  SetStr(e, "path", path.c_str());
  SetStr(e, "filename", name.c_str());
  SendEvent(e);
  return TRUE;
}

void OnDownloadStarted(WebKitWebContext*, WebKitDownload* download,
                       gpointer) {
  g_signal_connect(download, "decide-destination",
                   G_CALLBACK(OnDownloadDecideDestination), nullptr);
  g_signal_connect(download, "notify::estimated-progress",
                   G_CALLBACK(OnDownloadProgress), nullptr);
  g_signal_connect(download, "finished", G_CALLBACK(OnDownloadFinished),
                   nullptr);
}

// --------------------------------------------------------- webview events -

void OnUriChanged(WebKitWebView* view, GParamSpec*, gpointer) {
  SendNavState(view);
}
void OnTitleChanged(WebKitWebView* view, GParamSpec*, gpointer) {
  SendNavState(view);
}
void OnProgressChanged(WebKitWebView* view, GParamSpec*, gpointer) {
  FlValue* e = MakeEvent("loading", TabIdOf(GTK_WIDGET(view)));
  fl_value_set_string_take(
      e, "progress",
      fl_value_new_float(webkit_web_view_get_estimated_load_progress(view)));
  fl_value_set_string_take(
      e, "loading", fl_value_new_bool(webkit_web_view_is_loading(view)));
  SendEvent(e);
}

void OnLoadChanged(WebKitWebView* view, WebKitLoadEvent event, gpointer) {
  if (event == WEBKIT_LOAD_FINISHED) {
    FlValue* e = MakeEvent("loadFinished", TabIdOf(GTK_WIDGET(view)));
    SetStr(e, "url", webkit_web_view_get_uri(view));
    SetStr(e, "title", webkit_web_view_get_title(view));
    SendEvent(e);
  }
  SendNavState(view);
}

gboolean OnLoadFailed(WebKitWebView* view, WebKitLoadEvent, const gchar* uri,
                      GError* error, gpointer) {
  // WebKit reports our own policy blocks / cancellations here too; only
  // surface real failures to the UI.
  if (error && (error->domain == WEBKIT_NETWORK_ERROR ||
                error->domain == WEBKIT_POLICY_ERROR)) {
    if (error->code == WEBKIT_NETWORK_ERROR_CANCELLED ||
        error->code == WEBKIT_POLICY_ERROR_FRAME_LOAD_INTERRUPTED_BY_POLICY_CHANGE) {
      return FALSE;
    }
  }
  FlValue* e = MakeEvent("loadFailed", TabIdOf(GTK_WIDGET(view)));
  SetStr(e, "url", uri);
  SetStr(e, "error", error ? error->message : "load failed");
  SendEvent(e);
  return FALSE;  // let WebKit show its error page as well
}

gboolean OnLoadFailedTls(WebKitWebView* view, const gchar* uri,
                         GTlsCertificate* certificate, GTlsCertificateFlags,
                         gpointer) {
  if (g.pending_tls_cert) g_object_unref(g.pending_tls_cert);
  g.pending_tls_cert = certificate
                           ? G_TLS_CERTIFICATE(g_object_ref(certificate))
                           : nullptr;
  g.pending_tls_host = HostOf(uri ? uri : "");
  g.pending_tls_tab = TabIdOf(GTK_WIDGET(view));
  FlValue* e = MakeEvent("tlsError", g.pending_tls_tab);
  SetStr(e, "url", uri);
  SetStr(e, "host", g.pending_tls_host.c_str());
  SendEvent(e);
  return TRUE;  // handled: page stays blocked until user explicitly allows
}

gboolean OnDecidePolicy(WebKitWebView* view, WebKitPolicyDecision* decision,
                        WebKitPolicyDecisionType type, gpointer) {
  int id = TabIdOf(GTK_WIDGET(view));
  if (type == WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION ||
      type == WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION) {
    WebKitNavigationPolicyDecision* nav =
        WEBKIT_NAVIGATION_POLICY_DECISION(decision);
    WebKitNavigationAction* action =
        webkit_navigation_policy_decision_get_navigation_action(nav);
    WebKitURIRequest* req = webkit_navigation_action_get_request(action);
    const char* uri = req ? webkit_uri_request_get_uri(req) : "";
    std::string url = uri ? uri : "";
    // frame_name is NULL for the main frame, set for subframe targets.
    bool main_frame =
        webkit_navigation_action_get_frame_name(action) == nullptr;

    if (g.kill_switch &&
        (url.rfind("http://", 0) == 0 || url.rfind("https://", 0) == 0 ||
         url.rfind("ws://", 0) == 0 || url.rfind("wss://", 0) == 0)) {
      webkit_policy_decision_ignore(decision);
      FlValue* e = MakeEvent("blocked", id);
      SetStr(e, "reason", "killSwitch");
      SetStr(e, "url", url.c_str());
      SendEvent(e);
      return TRUE;
    }
    if (type == WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION) {
      // No popup windows: open as a Netline tab instead.
      webkit_policy_decision_ignore(decision);
      FlValue* e = MakeEvent("newTab", id);
      SetStr(e, "url", url.c_str());
      SendEvent(e);
      return TRUE;
    }
    if (g.shield && !main_frame && HostBlocked(HostOf(url))) {
      webkit_policy_decision_ignore(decision);
      FlValue* e = MakeEvent("blocked", id);
      SetStr(e, "reason", "shield");
      SetStr(e, "url", url.c_str());
      SendEvent(e);
      return TRUE;
    }
    return FALSE;  // default: use
  }
  if (type == WEBKIT_POLICY_DECISION_TYPE_RESPONSE) {
    WebKitResponsePolicyDecision* resp =
        WEBKIT_RESPONSE_POLICY_DECISION(decision);
    if (!webkit_response_policy_decision_is_mime_type_supported(resp)) {
      webkit_policy_decision_download(decision);
      return TRUE;
    }
  }
  return FALSE;
}

GtkWidget* OnCreateWebView(WebKitWebView* view,
                           WebKitNavigationAction* action, gpointer) {
  WebKitURIRequest* req = webkit_navigation_action_get_request(action);
  const char* uri = req ? webkit_uri_request_get_uri(req) : "";
  FlValue* e = MakeEvent("newTab", TabIdOf(GTK_WIDGET(view)));
  SetStr(e, "url", uri ? uri : "");
  SendEvent(e);
  return nullptr;  // Dart creates a real tab; no orphan native window
}

gboolean OnPermissionRequest(WebKitWebView* view,
                             WebKitPermissionRequest* request, gpointer) {
  // Deny by default (camera/mic/geolocation/notifications); tell the user.
  webkit_permission_request_deny(request);
  FlValue* e = MakeEvent("permissionDenied", TabIdOf(GTK_WIDGET(view)));
  SetStr(e, "kind", G_OBJECT_TYPE_NAME(request));
  SendEvent(e);
  return TRUE;
}

void OnResourceLoadStarted(WebKitWebView* view, WebKitWebResource* resource,
                           WebKitURIRequest* request, gpointer) {
  (void)resource;
  if (!g.shield) return;
  const char* uri = webkit_uri_request_get_uri(request);
  if (uri && HostBlocked(HostOf(uri))) {
    // The compiled content filter blocks this subresource; counting the
    // match here is how the shield counter gets subresource numbers.
    // (Labelled in the UI as matched/blocked by the blocklist.)
    FlValue* e = MakeEvent("blocked", TabIdOf(GTK_WIDGET(view)));
    SetStr(e, "reason", "shieldResource");
    SetStr(e, "url", uri);
    SendEvent(e);
  }
}

// Browser shortcuts while the web page (not Flutter) has keyboard focus.
gboolean OnWebViewKeyPress(GtkWidget* widget, GdkEventKey* event, gpointer) {
  bool ctrl = (event->state & GDK_CONTROL_MASK) != 0;
  bool shift = (event->state & GDK_SHIFT_MASK) != 0;
  guint key = gdk_keyval_to_lower(event->keyval);
  const char* shortcut = nullptr;
  if (event->keyval == GDK_KEY_F11) shortcut = "fullscreen";
  if (event->keyval == GDK_KEY_F12) shortcut = "inspector";
  if (ctrl && !shift) {
    if (key == GDK_KEY_t) shortcut = "newTab";
    if (key == GDK_KEY_w) shortcut = "closeTab";
    if (key == GDK_KEY_l) shortcut = "focusAddress";
    if (key == GDK_KEY_f) shortcut = "find";
    if (key == GDK_KEY_r) shortcut = "reload";
    if (key == GDK_KEY_d) shortcut = "bookmark";
    if (key == GDK_KEY_h) shortcut = "history";
    if (key == GDK_KEY_p) shortcut = "print";
    if (key == GDK_KEY_Tab) shortcut = "nextTab";
    if (key == GDK_KEY_plus || key == GDK_KEY_equal) shortcut = "zoomIn";
    if (key == GDK_KEY_minus) shortcut = "zoomOut";
    if (key == GDK_KEY_0) shortcut = "zoomReset";
    if (key >= GDK_KEY_1 && key <= GDK_KEY_9) shortcut = "tabIndex";
  }
  if (ctrl && shift) {
    if (key == GDK_KEY_Tab || key == GDK_KEY_ISO_Left_Tab)
      shortcut = "prevTab";
    if (key == GDK_KEY_r) shortcut = "reloadBypassCache";
    if (key == GDK_KEY_t) shortcut = "reopenTab";
  }
  if (!shortcut) return FALSE;
  FlValue* e = MakeEvent("shortcut", TabIdOf(widget));
  SetStr(e, "name", shortcut);
  fl_value_set_string_take(
      e, "index",
      fl_value_new_int(key >= GDK_KEY_1 && key <= GDK_KEY_9
                           ? static_cast<int>(key - GDK_KEY_1)
                           : -1));
  SendEvent(e);
  return TRUE;
}

gboolean OnEnterFullscreen(WebKitWebView*, gpointer) {
  gtk_window_fullscreen(g.window);
  return TRUE;
}
gboolean OnLeaveFullscreen(WebKitWebView*, gpointer) {
  gtk_window_unfullscreen(g.window);
  return TRUE;
}

void OnFindFound(WebKitFindController* controller, guint match_count,
                 gpointer user_data) {
  FlValue* e = MakeEvent("findResult", GPOINTER_TO_INT(user_data));
  fl_value_set_string_take(e, "count", fl_value_new_int(match_count));
  SendEvent(e);
  (void)controller;
}
void OnFindFailed(WebKitFindController*, gpointer user_data) {
  FlValue* e = MakeEvent("findResult", GPOINTER_TO_INT(user_data));
  fl_value_set_string_take(e, "count", fl_value_new_int(0));
  SendEvent(e);
}

GtkWidget* CreateWebView(int id) {
  WebKitUserContentManager* manager = webkit_user_content_manager_new();
  ApplyShieldToManager(manager);
  WebKitSettings* settings = webkit_settings_new_with_settings(
      "enable-developer-extras", TRUE, "enable-smooth-scrolling", TRUE,
      "enable-page-cache", TRUE, "javascript-can-open-windows-automatically",
      FALSE, "media-playback-requires-user-gesture", TRUE,
      "enable-media-stream", TRUE, "enable-webrtc", TRUE,
      "enable-encrypted-media", TRUE, nullptr);
  webkit_settings_set_user_agent_with_application_details(settings, "Netline",
                                                          "1.1.0");
  GtkWidget* widget = GTK_WIDGET(g_object_new(
      WEBKIT_TYPE_WEB_VIEW, "user-content-manager", manager, "settings",
      settings, nullptr));
  g_object_unref(manager);
  g_object_unref(settings);
  WebKitWebView* view = WEBKIT_WEB_VIEW(widget);
  g_object_set_data(G_OBJECT(widget), "nl-tab-id", GINT_TO_POINTER(id));

  g_signal_connect(view, "notify::uri", G_CALLBACK(OnUriChanged), nullptr);
  g_signal_connect(view, "notify::title", G_CALLBACK(OnTitleChanged),
                   nullptr);
  g_signal_connect(view, "notify::estimated-load-progress",
                   G_CALLBACK(OnProgressChanged), nullptr);
  g_signal_connect(view, "load-changed", G_CALLBACK(OnLoadChanged), nullptr);
  g_signal_connect(view, "load-failed", G_CALLBACK(OnLoadFailed), nullptr);
  g_signal_connect(view, "load-failed-with-tls-errors",
                   G_CALLBACK(OnLoadFailedTls), nullptr);
  g_signal_connect(view, "decide-policy", G_CALLBACK(OnDecidePolicy),
                   nullptr);
  g_signal_connect(view, "create", G_CALLBACK(OnCreateWebView), nullptr);
  g_signal_connect(view, "permission-request",
                   G_CALLBACK(OnPermissionRequest), nullptr);
  g_signal_connect(view, "resource-load-started",
                   G_CALLBACK(OnResourceLoadStarted), nullptr);
  g_signal_connect(widget, "key-press-event",
                   G_CALLBACK(OnWebViewKeyPress), nullptr);
  g_signal_connect(view, "enter-fullscreen",
                   G_CALLBACK(OnEnterFullscreen), nullptr);
  g_signal_connect(view, "leave-fullscreen",
                   G_CALLBACK(OnLeaveFullscreen), nullptr);
  WebKitFindController* find = webkit_web_view_get_find_controller(view);
  g_signal_connect(find, "found-text", G_CALLBACK(OnFindFound),
                   GINT_TO_POINTER(id));
  g_signal_connect(find, "failed-to-find-text", G_CALLBACK(OnFindFailed),
                   GINT_TO_POINTER(id));

  gtk_fixed_put(g.fixed, widget, 0, 0);
  gtk_widget_hide(widget);
  return widget;
}

// ---------------------------------------------------------- method calls --

FlValue* ArgLookup(FlValue* args, const char* key) {
  if (!args || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) return nullptr;
  return fl_value_lookup_string(args, key);
}
const char* ArgString(FlValue* args, const char* key, const char* fallback) {
  FlValue* v = ArgLookup(args, key);
  return (v && fl_value_get_type(v) == FL_VALUE_TYPE_STRING)
             ? fl_value_get_string(v)
             : fallback;
}
int ArgInt(FlValue* args, const char* key, int fallback) {
  FlValue* v = ArgLookup(args, key);
  if (!v) return fallback;
  if (fl_value_get_type(v) == FL_VALUE_TYPE_INT)
    return static_cast<int>(fl_value_get_int(v));
  if (fl_value_get_type(v) == FL_VALUE_TYPE_FLOAT)
    return static_cast<int>(fl_value_get_float(v));
  return fallback;
}
double ArgDouble(FlValue* args, const char* key, double fallback) {
  FlValue* v = ArgLookup(args, key);
  if (!v) return fallback;
  if (fl_value_get_type(v) == FL_VALUE_TYPE_FLOAT) return fl_value_get_float(v);
  if (fl_value_get_type(v) == FL_VALUE_TYPE_INT) return fl_value_get_int(v);
  return fallback;
}
bool ArgBool(FlValue* args, const char* key, bool fallback) {
  FlValue* v = ArgLookup(args, key);
  return (v && fl_value_get_type(v) == FL_VALUE_TYPE_BOOL)
             ? fl_value_get_bool(v)
             : fallback;
}

void RespondOk(FlMethodCall* call) {
  g_autoptr(GError) error = nullptr;
  fl_method_call_respond_success(call, fl_value_new_bool(true), &error);
}
void RespondValue(FlMethodCall* call, FlValue* value) {
  g_autoptr(GError) error = nullptr;
  fl_method_call_respond_success(call, value, &error);
  fl_value_unref(value);
}

struct JsCall {
  FlMethodCall* call;
};
void OnJsFinished(GObject* source, GAsyncResult* result, gpointer user_data) {
  JsCall* js = static_cast<JsCall*>(user_data);
  GError* error = nullptr;
  JSCValue* value = webkit_web_view_evaluate_javascript_finish(
      WEBKIT_WEB_VIEW(source), result, &error);
  if (value) {
    g_autofree char* text = jsc_value_to_string(value);
    RespondValue(js->call, fl_value_new_string(text ? text : ""));
    g_object_unref(value);
  } else {
    if (error) g_error_free(error);
    RespondValue(js->call, fl_value_new_null());
  }
  g_object_unref(js->call);
  delete js;
}

void MethodCallHandler(FlMethodChannel*, FlMethodCall* call, gpointer) {
  const char* method = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);
  int id = ArgInt(args, "id", -1);
  WebKitWebView* view = id >= 0 ? WebViewFor(id) : nullptr;
  std::string m = method ? method : "";

  if (m == "createTab") {
    if (!WebViewFor(id)) g.tabs[id] = CreateWebView(id);
    const char* url = ArgString(args, "url", "");
    if (url && *url) webkit_web_view_load_uri(WebViewFor(id), url);
    ApplyBounds();
    RespondOk(call);
  } else if (m == "closeTab") {
    auto it = g.tabs.find(id);
    if (it != g.tabs.end()) {
      gtk_widget_destroy(it->second);
      g.tabs.erase(it);
    }
    if (g.active_id == id) g.active_id = -1;
    ApplyBounds();
    RespondOk(call);
  } else if (m == "setActiveTab") {
    g.active_id = id;
    ApplyBounds();
    if (view) SendNavState(view);
    RespondOk(call);
  } else if (m == "loadUrl" && view) {
    webkit_web_view_load_uri(view, ArgString(args, "url", "about:blank"));
    RespondOk(call);
  } else if (m == "goBack" && view) {
    webkit_web_view_go_back(view);
    RespondOk(call);
  } else if (m == "goForward" && view) {
    webkit_web_view_go_forward(view);
    RespondOk(call);
  } else if (m == "reload" && view) {
    if (ArgBool(args, "bypassCache", false))
      webkit_web_view_reload_bypass_cache(view);
    else
      webkit_web_view_reload(view);
    RespondOk(call);
  } else if (m == "stop" && view) {
    webkit_web_view_stop_loading(view);
    RespondOk(call);
  } else if (m == "setBounds") {
    g.bounds_x = static_cast<int>(std::lround(ArgDouble(args, "x", 0)));
    g.bounds_y = static_cast<int>(std::lround(ArgDouble(args, "y", 0)));
    g.bounds_w = static_cast<int>(std::lround(ArgDouble(args, "width", 0)));
    g.bounds_h = static_cast<int>(std::lround(ArgDouble(args, "height", 0)));
    g.bounds_visible = ArgBool(args, "visible", false);
    ApplyBounds();
    RespondOk(call);
  } else if (m == "setZoom" && view) {
    webkit_web_view_set_zoom_level(view, ArgDouble(args, "zoom", 1.0));
    RespondOk(call);
  } else if (m == "find" && view) {
    WebKitFindController* find = webkit_web_view_get_find_controller(view);
    guint32 options = WEBKIT_FIND_OPTIONS_CASE_INSENSITIVE |
                      WEBKIT_FIND_OPTIONS_WRAP_AROUND;
    if (!ArgBool(args, "forward", true)) options |= WEBKIT_FIND_OPTIONS_BACKWARDS;
    webkit_find_controller_search(find, ArgString(args, "query", ""), options,
                                  G_MAXUINT);
    RespondOk(call);
  } else if (m == "findStop" && view) {
    webkit_find_controller_search_finish(
        webkit_web_view_get_find_controller(view));
    RespondOk(call);
  } else if (m == "setShield") {
    g.shield = ArgBool(args, "enabled", true);
    FlValue* domains = ArgLookup(args, "domains");
    if (domains && fl_value_get_type(domains) == FL_VALUE_TYPE_LIST) {
      g.block_domains.clear();
      for (size_t i = 0; i < fl_value_get_length(domains); i++) {
        FlValue* d = fl_value_get_list_value(domains, i);
        if (d && fl_value_get_type(d) == FL_VALUE_TYPE_STRING)
          g.block_domains.push_back(Lower(fl_value_get_string(d)));
      }
      if (g.shield && !g.block_domains.empty()) CompileShieldFilter();
    }
    ApplyShieldToAllTabs();
    RespondOk(call);
  } else if (m == "setProxy") {
    const char* uri = ArgString(args, "uri", "");
    WebKitWebsiteDataManager* manager =
        webkit_web_context_get_website_data_manager(
            webkit_web_context_get_default());
    if (uri && *uri) {
      WebKitNetworkProxySettings* settings =
          webkit_network_proxy_settings_new(uri, nullptr);
      webkit_website_data_manager_set_network_proxy_settings(
          manager, WEBKIT_NETWORK_PROXY_MODE_CUSTOM, settings);
      webkit_network_proxy_settings_free(settings);
    } else {
      webkit_website_data_manager_set_network_proxy_settings(
          manager, WEBKIT_NETWORK_PROXY_MODE_NO_PROXY, nullptr);
    }
    RespondOk(call);
  } else if (m == "setKillSwitch") {
    g.kill_switch = ArgBool(args, "enabled", false);
    RespondOk(call);
  } else if (m == "evaluateJs" && view) {
    JsCall* js = new JsCall{FL_METHOD_CALL(g_object_ref(call))};
    webkit_web_view_evaluate_javascript(view, ArgString(args, "script", ""),
                                        -1, nullptr, nullptr, nullptr,
                                        OnJsFinished, js);
  } else if (m == "toggleFullscreen") {
    GdkWindow* gdk_window = gtk_widget_get_window(GTK_WIDGET(g.window));
    GdkWindowState state = gdk_window ? gdk_window_get_state(gdk_window)
                                      : GDK_WINDOW_STATE_WITHDRAWN;
    if (state & GDK_WINDOW_STATE_FULLSCREEN)
      gtk_window_unfullscreen(g.window);
    else
      gtk_window_fullscreen(g.window);
    RespondOk(call);
  } else if (m == "printPage" && view) {
    WebKitPrintOperation* op = webkit_print_operation_new(view);
    webkit_print_operation_run_dialog(op, g.window);
    g_object_unref(op);
    RespondOk(call);
  } else if (m == "showInspector" && view) {
    webkit_web_inspector_show(webkit_web_view_get_inspector(view));
    RespondOk(call);
  } else if (m == "clearBrowsingData") {
    WebKitWebsiteDataManager* manager =
        webkit_web_context_get_website_data_manager(
            webkit_web_context_get_default());
    webkit_website_data_manager_clear(manager, WEBKIT_WEBSITE_DATA_ALL, 0,
                                      nullptr, nullptr, nullptr);
    RespondOk(call);
  } else if (m == "allowTlsForHost" && view) {
    if (g.pending_tls_cert && !g.pending_tls_host.empty()) {
      webkit_web_context_allow_tls_certificate_for_host(
          webkit_web_context_get_default(), g.pending_tls_cert,
          g.pending_tls_host.c_str());
      webkit_web_view_reload(view);
    }
    RespondOk(call);
  } else if (m == "getVersions") {
    FlValue* v = fl_value_new_map();
    char buf[64];
    g_snprintf(buf, sizeof(buf), "%u.%u.%u",
               webkit_get_major_version(), webkit_get_minor_version(),
               webkit_get_micro_version());
    SetStr(v, "webkit", buf);
    g_snprintf(buf, sizeof(buf), "%u.%u.%u", gtk_get_major_version(),
               gtk_get_minor_version(), gtk_get_micro_version());
    SetStr(v, "gtk", buf);
    RespondValue(call, v);
  } else {
    g_autoptr(GError) error = nullptr;
    fl_method_call_respond_not_implemented(call, &error);
  }
}

// Keep FlView filling the whole window behind the web views.
void OnWindowSizeAllocate(GtkWidget*, GtkAllocation* allocation, gpointer) {
  if (g.view) {
    gtk_widget_set_size_request(GTK_WIDGET(g.view), allocation->width,
                                allocation->height);
  }
}

}  // namespace

void netline_engine_attach(GtkWindow* window, FlView* view) {
  g.window = window;
  g.view = view;
  g.fixed = GTK_FIXED(gtk_fixed_new());
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(g.fixed));
  gtk_widget_set_size_request(GTK_WIDGET(view), 1400, 860);
  gtk_fixed_put(g.fixed, GTK_WIDGET(view), 0, 0);
  gtk_widget_show(GTK_WIDGET(g.fixed));
  g_signal_connect(window, "size-allocate",
                   G_CALLBACK(OnWindowSizeAllocate), nullptr);

  // Default context: persistent storage under the user's data dir,
  // third-party cookies refused, downloads routed to ~/Downloads.
  WebKitWebContext* def = webkit_web_context_get_default();
  webkit_web_context_set_cache_model(def, WEBKIT_CACHE_MODEL_WEB_BROWSER);
  WebKitCookieManager* cookies =
      webkit_website_data_manager_get_cookie_manager(
          webkit_web_context_get_website_data_manager(def));
  g_autofree char* cookie_file = g_build_filename(
      g_get_user_data_dir(), "netline", "cookies.sqlite", nullptr);
  webkit_cookie_manager_set_persistent_storage(
      cookies, cookie_file, WEBKIT_COOKIE_PERSISTENT_STORAGE_SQLITE);
  webkit_cookie_manager_set_accept_policy(
      cookies, WEBKIT_COOKIE_POLICY_ACCEPT_NO_THIRD_PARTY);
  g_signal_connect(def, "download-started", G_CALLBACK(OnDownloadStarted),
                   nullptr);

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g.channel = fl_method_channel_new(fl_engine_get_binary_messenger(
                                        fl_view_get_engine(view)),
                                    "netline/desktop_engine",
                                    FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(g.channel, MethodCallHandler,
                                            nullptr, nullptr);
}
