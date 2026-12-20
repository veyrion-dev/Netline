// Netline Windows engine: WebView2 embedding behind the
// "netline/desktop_engine" method channel (same contract as Linux
// WebKitGTK and macOS WKWebView; see lib/desktop/engine.dart).
//
// HONEST ENGINE DISCLOSURE: WebView2 IS Chromium (the Microsoft Edge
// engine). Ahmed's no-Chromium rule is relaxed on Windows only, because no
// maintained embeddable non-Chromium engine exists for Windows (GeckoView
// is Android-only, XULRunner is dead, the WebKit Windows port has no
// embeddable SDK). See docs/desktop-windows-macos.md. The Evergreen
// WebView2 Runtime must be present on the user's machine (preinstalled on
// Windows 11 and most Windows 10; otherwise install Microsoft's Evergreen
// bootstrapper). This file is appended to the CI-generated
// windows/runner/flutter_window.cpp by packaging/windows/inject.py.
#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <WebView2.h>
#include <WebView2EnvironmentOptions.h>
#include <shlobj.h>
#include <wrl/client.h>
#include <wrl/event.h>

#include <algorithm>
#include <cctype>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <vector>

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;

namespace {

std::wstring Utf8ToWide(const std::string& s) {
  if (s.empty()) return L"";
  int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), nullptr, 0);
  std::wstring w(n, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), w.data(), n);
  return w;
}
std::string WideToUtf8(const std::wstring& w) {
  if (w.empty()) return "";
  int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(), nullptr, 0,
                              nullptr, nullptr);
  std::string s(n, '\0');
  WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(), s.data(), n,
                      nullptr, nullptr);
  return s;
}
std::string Lower(std::string s) {
  std::transform(s.begin(), s.end(), s.begin(),
                 [](unsigned char c) { return (char)std::tolower(c); });
  return s;
}
// Host part of a URL, lower-cased, without port. Empty for non-hierarchical.
std::string HostOf(const std::string& url) {
  auto p = url.find("://");
  if (p == std::string::npos) return "";
  std::string rest = url.substr(p + 3);
  size_t end = rest.find_first_of("/?#");
  std::string host = rest.substr(0, end);
  auto at = host.rfind('@');
  if (at != std::string::npos) host = host.substr(at + 1);
  auto colon = host.rfind(':');
  if (colon != std::string::npos &&
      host.find(']') == std::string::npos)
    host = host.substr(0, colon);
  return Lower(host);
}

struct Tab {
  int id = -1;
  std::string pending_url;
  ComPtr<ICoreWebView2Controller> controller;
  ComPtr<ICoreWebView2> webview;
  bool ready = false;
};

struct Engine {
  HWND parent = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel;
  ComPtr<ICoreWebView2Environment> env;
  bool env_creating = false;
  std::string proxy_uri;      // e.g. socks5://127.0.0.1:10808, "" = direct
  bool kill_switch = false;
  bool shield_on = false;
  std::set<std::string> shield_domains;
  std::set<std::string> tls_allowed_hosts;
  std::map<int, std::shared_ptr<Tab>> tabs;
  int active_id = -1;
  double bx = 0, by = 0, bw = 0, bh = 0;
  bool bounds_visible = false;
};

Engine& E() {
  static Engine e;
  return e;
}

void SendEvent(const std::string& type, int id,
               flutter::EncodableMap extra = {}) {
  if (!E().channel) return;
  flutter::EncodableMap m;
  m[flutter::EncodableValue("type")] = flutter::EncodableValue(type);
  m[flutter::EncodableValue("id")] = flutter::EncodableValue(id);
  for (auto& kv : extra) m[kv.first] = kv.second;
  E().channel->InvokeMethod("event", std::make_unique<flutter::EncodableValue>(m));
}

bool HostBlocked(const std::string& host) {
  if (!E().shield_on || host.empty()) return false;
  std::string h = host;
  while (true) {
    if (E().shield_domains.count(h)) return true;
    auto dot = h.find('.');
    if (dot == std::string::npos) return false;
    h = h.substr(dot + 1);
  }
}

void ApplyBounds() {
  double scale = E().parent ? GetDpiForWindow(E().parent) / 96.0 : 1.0;
  if (scale <= 0) scale = 1.0;
  RECT r{(LONG)(E().bx * scale), (LONG)(E().by * scale),
         (LONG)((E().bx + E().bw) * scale), (LONG)((E().by + E().bh) * scale)};
  for (auto& kv : E().tabs) {
    auto& t = kv.second;
    if (!t->controller) continue;
    BOOL visible = (kv.first == E().active_id && E().bounds_visible) ? TRUE : FALSE;
    t->controller->put_IsVisible(visible);
    if (visible) t->controller->put_Bounds(r);
  }
}

void SendNav(const std::shared_ptr<Tab>& t, bool loading) {
  if (!t->webview) return;
  LPWSTR uri = nullptr;
  LPWSTR title = nullptr;
  t->webview->get_Source(&uri);
  t->webview->get_DocumentTitle(&title);
  BOOL back = FALSE, fwd = FALSE;
  t->webview->get_CanGoBack(&back);
  t->webview->get_CanGoForward(&fwd);
  flutter::EncodableMap m;
  m[flutter::EncodableValue("url")] =
      flutter::EncodableValue(uri ? WideToUtf8(uri) : "");
  m[flutter::EncodableValue("title")] =
      flutter::EncodableValue(title ? WideToUtf8(title) : "");
  m[flutter::EncodableValue("canBack")] = flutter::EncodableValue(back == TRUE);
  m[flutter::EncodableValue("canForward")] =
      flutter::EncodableValue(fwd == TRUE);
  m[flutter::EncodableValue("loading")] = flutter::EncodableValue(loading);
  m[flutter::EncodableValue("progress")] =
      flutter::EncodableValue(loading ? 0.5 : 1.0);
  SendEvent("nav", t->id, m);
  if (uri) CoTaskMemFree(uri);
  if (title) CoTaskMemFree(title);
}

void RegisterTabEvents(const std::shared_ptr<Tab>& t) {
  auto* wv = t->webview.Get();
  EventRegistrationToken tok;
  wv->add_NavigationStarting(
      Callback<ICoreWebView2NavigationStartingEventHandler>(
          [t](ICoreWebView2*, ICoreWebView2NavigationStartingEventArgs* args)
              -> HRESULT {
            LPWSTR uri = nullptr;
            args->get_Uri(&uri);
            std::string url = uri ? WideToUtf8(uri) : "";
            if (uri) CoTaskMemFree(uri);
            if (E().kill_switch && E().proxy_uri.empty()) {
              args->put_Cancel(TRUE);
              flutter::EncodableMap m;
              m[flutter::EncodableValue("reason")] =
                  flutter::EncodableValue("killSwitch");
              SendEvent("blocked", t->id, m);
              return S_OK;
            }
            SendNav(t, true);
            return S_OK;
          })
          .Get(),
      &tok);
  wv->add_NavigationCompleted(
      Callback<ICoreWebView2NavigationCompletedEventHandler>(
          [t](ICoreWebView2*, ICoreWebView2NavigationCompletedEventArgs* args)
              -> HRESULT {
            BOOL ok = FALSE;
            args->get_IsSuccess(&ok);
            SendNav(t, false);
            if (ok) {
              LPWSTR uri = nullptr;
              LPWSTR title = nullptr;
              t->webview->get_Source(&uri);
              t->webview->get_DocumentTitle(&title);
              flutter::EncodableMap m;
              m[flutter::EncodableValue("url")] =
                  flutter::EncodableValue(uri ? WideToUtf8(uri) : "");
              m[flutter::EncodableValue("title")] =
                  flutter::EncodableValue(title ? WideToUtf8(title) : "");
              SendEvent("loadFinished", t->id, m);
              if (uri) CoTaskMemFree(uri);
              if (title) CoTaskMemFree(title);
            } else {
              COREWEBVIEW2_WEB_ERROR_STATUS st;
              args->get_WebErrorStatus(&st);
              flutter::EncodableMap m;
              m[flutter::EncodableValue("error")] =
                  flutter::EncodableValue("WebView2 error " +
                                          std::to_string((int)st));
              SendEvent("loadFailed", t->id, m);
            }
            return S_OK;
          })
          .Get(),
      &tok);
  wv->add_SourceChanged(
      Callback<ICoreWebView2SourceChangedEventHandler>(
          [t](ICoreWebView2*, ICoreWebView2SourceChangedEventArgs*) -> HRESULT {
            SendNav(t, false);
            return S_OK;
          })
          .Get(),
      &tok);
  wv->add_DocumentTitleChanged(
      Callback<ICoreWebView2DocumentTitleChangedEventHandler>(
          [t](ICoreWebView2*, IUnknown*) -> HRESULT {
            SendNav(t, false);
            return S_OK;
          })
          .Get(),
      &tok);
  wv->add_HistoryChanged(
      Callback<ICoreWebView2HistoryChangedEventHandler>(
          [t](ICoreWebView2*, IUnknown*) -> HRESULT {
            SendNav(t, false);
            return S_OK;
          })
          .Get(),
      &tok);
  // Shield: block requests to blocklisted domains (and subdomains).
  wv->AddWebResourceRequestedFilter(L"*", COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL);
  wv->add_WebResourceRequested(
      Callback<ICoreWebView2WebResourceRequestedEventHandler>(
          [t](ICoreWebView2*, ICoreWebView2WebResourceRequestedEventArgs* args)
              -> HRESULT {
            ComPtr<ICoreWebView2WebResourceRequest> req;
            if (FAILED(args->get_Request(&req)) || !req) return S_OK;
            LPWSTR uri = nullptr;
            req->get_Uri(&uri);
            std::string url = uri ? WideToUtf8(uri) : "";
            if (uri) CoTaskMemFree(uri);
            if (HostBlocked(HostOf(url)) && E().env) {
              ComPtr<ICoreWebView2WebResourceResponse> resp;
              if (SUCCEEDED(E().env->CreateWebResourceResponse(
                      nullptr, 403, L"Blocked by Netline Shield", L"",
                      &resp)) &&
                  resp) {
                args->put_Response(resp.Get());
                SendEvent("blocked", t->id);
              }
            }
            return S_OK;
          })
          .Get(),
      &tok);
  wv->add_NewWindowRequested(
      Callback<ICoreWebView2NewWindowRequestedEventHandler>(
          [t](ICoreWebView2*, ICoreWebView2NewWindowRequestedEventArgs* args)
              -> HRESULT {
            LPWSTR uri = nullptr;
            args->get_Uri(&uri);
            flutter::EncodableMap m;
            m[flutter::EncodableValue("url")] =
                flutter::EncodableValue(uri ? WideToUtf8(uri) : "");
            if (uri) CoTaskMemFree(uri);
            args->put_Handled(TRUE);
            SendEvent("newTab", t->id, m);
            return S_OK;
          })
          .Get(),
      &tok);
  wv->add_PermissionRequested(
      Callback<ICoreWebView2PermissionRequestedEventHandler>(
          [t](ICoreWebView2*, ICoreWebView2PermissionRequestedEventArgs* args)
              -> HRESULT {
            // Deny by default, like the Linux runner; Dart shows a notice.
            args->put_State(COREWEBVIEW2_PERMISSION_STATE_DENY);
            SendEvent("permissionDenied", t->id);
            return S_OK;
          })
          .Get(),
      &tok);
  ComPtr<ICoreWebView2_4> wv4;
  if (SUCCEEDED(wv->QueryInterface(IID_PPV_ARGS(&wv4))) && wv4) {
    wv4->add_DownloadStarting(
        Callback<ICoreWebView2DownloadStartingEventHandler>(
            [t](ICoreWebView2*,
                ICoreWebView2DownloadStartingEventArgs* args) -> HRESULT {
              ComPtr<ICoreWebView2DownloadOperation> op;
              args->get_DownloadOperation(&op);
              LPWSTR path = nullptr;
              args->get_ResultFilePath(&path);
              std::string p = path ? WideToUtf8(path) : "";
              if (path) CoTaskMemFree(path);
              std::string name = p;
              auto slash = name.find_last_of("\\/");
              if (slash != std::string::npos) name = name.substr(slash + 1);
              auto emit = [t, p, name](const std::string& state) {
                flutter::EncodableMap m;
                m[flutter::EncodableValue("state")] =
                    flutter::EncodableValue(state);
                m[flutter::EncodableValue("path")] = flutter::EncodableValue(p);
                m[flutter::EncodableValue("filename")] =
                    flutter::EncodableValue(name);
                SendEvent("download", t->id, m);
              };
              emit("started");
              args->put_Handled(TRUE);  // no default dialog; Dart tracks it
              if (op) {
                EventRegistrationToken dtok;
                op->add_StateChanged(
                    Callback<ICoreWebView2StateChangedEventHandler>(
                        [op, emit](ICoreWebView2DownloadOperation* o,
                                   IUnknown*) -> HRESULT {
                          COREWEBVIEW2_DOWNLOAD_STATE st;
                          o->get_State(&st);
                          if (st == COREWEBVIEW2_DOWNLOAD_STATE_COMPLETED)
                            emit("finished");
                          else if (st ==
                                   COREWEBVIEW2_DOWNLOAD_STATE_INTERRUPTED)
                            emit("failed");
                          return S_OK;
                        })
                        .Get(),
                    &dtok);
              }
              return S_OK;
            })
            .Get(),
        &tok);
  }
  ComPtr<ICoreWebView2_14> wv14;
  if (SUCCEEDED(wv->QueryInterface(IID_PPV_ARGS(&wv14))) && wv14) {
    wv14->add_ServerCertificateErrorDetected(
        Callback<ICoreWebView2ServerCertificateErrorDetectedEventHandler>(
            [t](ICoreWebView2*,
                ICoreWebView2ServerCertificateErrorDetectedEventArgs* args)
                -> HRESULT {
              LPWSTR uri = nullptr;
              args->get_RequestUri(&uri);
              std::string host = HostOf(uri ? WideToUtf8(uri) : "");
              if (uri) CoTaskMemFree(uri);
              if (E().tls_allowed_hosts.count(host)) {
                args->put_Action(COREWEBVIEW2_SERVER_CERTIFICATE_ERROR_ACTION_ALWAYS_ALLOW);
              } else {
                flutter::EncodableMap m;
                m[flutter::EncodableValue("host")] =
                    flutter::EncodableValue(host);
                SendEvent("tlsError", t->id, m);
                // Default action (cancel) stands until Dart allows the host.
              }
              return S_OK;
            })
            .Get(),
        &tok);
  }
}

void CreateController(const std::shared_ptr<Tab>& t) {
  if (!E().env || t->controller) return;
  E().env->CreateCoreWebView2Controller(
      E().parent,
      Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
          [t](HRESULT hr, ICoreWebView2Controller* controller) -> HRESULT {
            if (FAILED(hr) || !controller) return S_OK;
            t->controller = controller;
            controller->get_CoreWebView2(&t->webview);
            t->ready = true;
            if (t->webview) {
              ComPtr<ICoreWebView2Settings> settings;
              if (SUCCEEDED(t->webview->get_Settings(&settings)) && settings) {
                settings->put_IsStatusBarEnabled(FALSE);
                settings->put_AreDefaultContextMenusEnabled(TRUE);
                settings->put_IsZoomControlEnabled(FALSE);
              }
              RegisterTabEvents(t);
              if (!t->pending_url.empty()) {
                t->webview->Navigate(Utf8ToWide(t->pending_url).c_str());
                t->pending_url.clear();
              }
            }
            ApplyBounds();
            return S_OK;
          })
          .Get());
}

std::wstring UserDataFolder() {
  PWSTR local = nullptr;
  std::wstring folder = L"NetlineWebView2";
  if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr,
                                     &local)) &&
      local) {
    folder = std::wstring(local) + L"\\Netline\\WebView2";
    CoTaskMemFree(local);
  }
  return folder;
}

void EnsureEnvironment() {
  if (E().env || E().env_creating) return;
  E().env_creating = true;
  ComPtr<ICoreWebView2EnvironmentOptions> options;
  // Environment options object is created via the loader helper in newer
  // SDKs; the proxy is instead passed through the well-known environment
  // variable-free route below when options creation is unavailable.
  std::wstring args;
  if (!E().proxy_uri.empty()) {
    // Chromium accepts socks5://host:port directly as --proxy-server.
    args = L"--proxy-server=" + Utf8ToWide(E().proxy_uri);
  }
  auto done = Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
      [](HRESULT hr, ICoreWebView2Environment* env) -> HRESULT {
        E().env_creating = false;
        if (FAILED(hr) || !env) {
          flutter::EncodableMap m;
          m[flutter::EncodableValue("error")] = flutter::EncodableValue(
              "WebView2 Runtime not found. Install Microsoft's Evergreen "
              "WebView2 Runtime, then restart Netline.");
          SendEvent("loadFailed", E().active_id, m);
          return S_OK;
        }
        E().env = env;
        for (auto& kv : E().tabs) CreateController(kv.second);
        return S_OK;
      });
  if (!args.empty()) {
    options = Microsoft::WRL::Make<CoreWebView2EnvironmentOptions>();
    if (options) {
      options->put_AdditionalBrowserArguments(args.c_str());
      CreateCoreWebView2EnvironmentWithOptions(nullptr,
                                               UserDataFolder().c_str(),
                                               options.Get(), done.Get());
      return;
    }
  }
  CreateCoreWebView2EnvironmentWithOptions(nullptr, UserDataFolder().c_str(),
                                           nullptr, done.Get());
}

// Proxy changes need a fresh environment (browser args are fixed at
// creation). Recreate controllers, preserving each tab's current URL.
void RecreateForProxyChange() {
  for (auto& kv : E().tabs) {
    auto& t = kv.second;
    if (t->webview) {
      LPWSTR uri = nullptr;
      t->webview->get_Source(&uri);
      if (uri) {
        t->pending_url = WideToUtf8(uri);
        CoTaskMemFree(uri);
      }
    }
    if (t->controller) t->controller->Close();
    t->controller.Reset();
    t->webview.Reset();
    t->ready = false;
  }
  E().env.Reset();
  EnsureEnvironment();
}

const flutter::EncodableMap* ArgsMap(const flutter::EncodableValue* v) {
  if (!v) return nullptr;
  return std::get_if<flutter::EncodableMap>(v);
}
std::string ArgStr(const flutter::EncodableMap& m, const char* key) {
  auto it = m.find(flutter::EncodableValue(key));
  if (it == m.end()) return "";
  if (auto* s = std::get_if<std::string>(&it->second)) return *s;
  return "";
}
int ArgInt(const flutter::EncodableMap& m, const char* key, int dflt = -1) {
  auto it = m.find(flutter::EncodableValue(key));
  if (it == m.end()) return dflt;
  if (auto* i = std::get_if<int>(&it->second)) return *i;
  if (auto* l = std::get_if<int64_t>(&it->second)) return (int)*l;
  if (auto* d = std::get_if<double>(&it->second)) return (int)*d;
  return dflt;
}
double ArgDouble(const flutter::EncodableMap& m, const char* key,
                 double dflt = 0) {
  auto it = m.find(flutter::EncodableValue(key));
  if (it == m.end()) return dflt;
  if (auto* d = std::get_if<double>(&it->second)) return *d;
  if (auto* i = std::get_if<int>(&it->second)) return *i;
  return dflt;
}
bool ArgBool(const flutter::EncodableMap& m, const char* key) {
  auto it = m.find(flutter::EncodableValue(key));
  if (it == m.end()) return false;
  if (auto* b = std::get_if<bool>(&it->second)) return *b;
  return false;
}
std::shared_ptr<Tab> FindTab(int id) {
  auto it = E().tabs.find(id);
  return it == E().tabs.end() ? nullptr : it->second;
}

}  // namespace

void NetlineEngineRegister(flutter::BinaryMessenger* messenger, HWND parent) {
  E().parent = parent;
  E().channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "netline/desktop_engine",
          &flutter::StandardMethodCodec::GetInstance());
  E().channel->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        const std::string& method = call.method_name();
        flutter::EncodableMap empty;
        const flutter::EncodableMap& args =
            ArgsMap(call.arguments()) ? *ArgsMap(call.arguments()) : empty;
        int id = ArgInt(args, "id");
        auto tab = FindTab(id);
        auto ok = [&]() { result->Success(); };

        if (method == "createTab") {
          if (!tab) {
            tab = std::make_shared<Tab>();
            tab->id = id;
            E().tabs[id] = tab;
          }
          std::string url = ArgStr(args, "url");
          if (!url.empty()) {
            if (tab->webview)
              tab->webview->Navigate(Utf8ToWide(url).c_str());
            else
              tab->pending_url = url;
          }
          EnsureEnvironment();
          if (E().env) CreateController(tab);
          ok();
        } else if (method == "closeTab") {
          if (tab) {
            if (tab->controller) tab->controller->Close();
            E().tabs.erase(id);
          }
          ok();
        } else if (method == "setActiveTab") {
          E().active_id = id;
          ApplyBounds();
          ok();
        } else if (method == "loadUrl") {
          std::string url = ArgStr(args, "url");
          if (tab) {
            if (tab->webview)
              tab->webview->Navigate(Utf8ToWide(url).c_str());
            else
              tab->pending_url = url;
          }
          ok();
        } else if (method == "goBack") {
          if (tab && tab->webview) tab->webview->GoBack();
          ok();
        } else if (method == "goForward") {
          if (tab && tab->webview) tab->webview->GoForward();
          ok();
        } else if (method == "reload") {
          if (tab && tab->webview) tab->webview->Reload();
          ok();
        } else if (method == "stop") {
          if (tab && tab->webview) tab->webview->Stop();
          ok();
        } else if (method == "setBounds") {
          E().bx = ArgDouble(args, "x");
          E().by = ArgDouble(args, "y");
          E().bw = ArgDouble(args, "width");
          E().bh = ArgDouble(args, "height");
          E().bounds_visible = ArgBool(args, "visible");
          ApplyBounds();
          ok();
        } else if (method == "setZoom") {
          if (tab && tab->controller)
            tab->controller->put_ZoomFactor(ArgDouble(args, "zoom", 1.0));
          ok();
        } else if (method == "find") {
          std::string q = ArgStr(args, "query");
          if (tab && tab->webview && !q.empty()) {
            // window.find has no total-count API; report 1/0 honestly.
            std::string js = "window.find(" +
                             std::string("\"") + q + "\", false, " +
                             (ArgBool(args, "forward") ? "false" : "true") +
                             ", true)";
            int tid = id;
            tab->webview->ExecuteScript(
                Utf8ToWide(js).c_str(),
                Callback<ICoreWebView2ExecuteScriptCompletedHandler>(
                    [tid](HRESULT, LPCWSTR res) -> HRESULT {
                      bool found = res && std::wstring(res) == L"true";
                      flutter::EncodableMap m;
                      m[flutter::EncodableValue("count")] =
                          flutter::EncodableValue(found ? 1 : 0);
                      SendEvent("findResult", tid, m);
                      return S_OK;
                    })
                    .Get());
          }
          ok();
        } else if (method == "findStop") {
          if (tab && tab->webview)
            tab->webview->ExecuteScript(L"window.getSelection().removeAllRanges()",
                                        nullptr);
          ok();
        } else if (method == "setShield") {
          E().shield_on = ArgBool(args, "enabled");
          E().shield_domains.clear();
          auto it = args.find(flutter::EncodableValue("domains"));
          if (it != args.end()) {
            if (auto* list = std::get_if<flutter::EncodableList>(&it->second)) {
              for (auto& v : *list)
                if (auto* s = std::get_if<std::string>(&v))
                  E().shield_domains.insert(Lower(*s));
            }
          }
          flutter::EncodableMap m;
          m[flutter::EncodableValue("ok")] = flutter::EncodableValue(true);
          SendEvent("shieldReady", -1, m);
          ok();
        } else if (method == "setProxy") {
          std::string uri = ArgStr(args, "uri");
          if (uri != E().proxy_uri) {
            E().proxy_uri = uri;
            if (E().env || E().env_creating) RecreateForProxyChange();
          }
          ok();
        } else if (method == "setKillSwitch") {
          E().kill_switch = ArgBool(args, "enabled");
          ok();
        } else if (method == "evaluateJs") {
          if (tab && tab->webview) {
            // MethodResult must outlive the async callback: share it.
            auto shared = std::shared_ptr<
                flutter::MethodResult<flutter::EncodableValue>>(
                result.release());
            tab->webview->ExecuteScript(
                Utf8ToWide(ArgStr(args, "script")).c_str(),
                Callback<ICoreWebView2ExecuteScriptCompletedHandler>(
                    [shared](HRESULT hr, LPCWSTR res) -> HRESULT {
                      if (SUCCEEDED(hr) && res)
                        shared->Success(flutter::EncodableValue(WideToUtf8(res)));
                      else
                        shared->Success(flutter::EncodableValue());
                      return S_OK;
                    })
                    .Get());
          } else {
            result->Success(flutter::EncodableValue());
          }
        } else if (method == "toggleFullscreen") {
          result->Error("notImplemented",
                        "Fullscreen toggle is not implemented on Windows yet.");
        } else if (method == "printPage") {
          bool done = false;
          if (tab && tab->webview) {
            ComPtr<ICoreWebView2_16> wv16;
            if (SUCCEEDED(tab->webview->QueryInterface(IID_PPV_ARGS(&wv16))) &&
                wv16) {
              done = SUCCEEDED(wv16->ShowPrintUI(
                  COREWEBVIEW2_PRINT_DIALOG_KIND_BROWSER));
            }
          }
          if (done)
            ok();
          else
            result->Error("notImplemented",
                          "Print UI needs a newer WebView2 Runtime.");
        } else if (method == "showInspector") {
          if (tab && tab->webview) {
            tab->webview->OpenDevToolsWindow();
            ok();
          } else {
            result->Error("noTab", "No active web view.");
          }
        } else if (method == "clearBrowsingData") {
          bool done = false;
          if (tab && tab->webview) {
            ComPtr<ICoreWebView2_13> wv13;
            ComPtr<ICoreWebView2Profile> profile;
            if (SUCCEEDED(tab->webview->QueryInterface(IID_PPV_ARGS(&wv13))) &&
                wv13 && SUCCEEDED(wv13->get_Profile(&profile)) && profile) {
              ComPtr<ICoreWebView2Profile2> p2;
              if (SUCCEEDED(profile->QueryInterface(IID_PPV_ARGS(&p2))) && p2) {
                done = SUCCEEDED(p2->ClearBrowsingData(
                    COREWEBVIEW2_BROWSING_DATA_KINDS_ALL_PROFILE, nullptr));
              }
            }
          }
          if (done)
            ok();
          else
            result->Error("notImplemented",
                          "Clearing data needs a newer WebView2 Runtime.");
        } else if (method == "allowTlsForHost") {
          if (tab && tab->webview) {
            LPWSTR uri = nullptr;
            tab->webview->get_Source(&uri);
            if (uri) {
              E().tls_allowed_hosts.insert(HostOf(WideToUtf8(uri)));
              CoTaskMemFree(uri);
              tab->webview->Reload();
            }
          }
          ok();
        } else if (method == "getVersions") {
          LPWSTR ver = nullptr;
          GetAvailableCoreWebView2BrowserVersionString(nullptr, &ver);
          flutter::EncodableMap m;
          m[flutter::EncodableValue("webkit")] = flutter::EncodableValue(
              std::string("WebView2 (Chromium) ") +
              (ver ? WideToUtf8(ver) : "runtime not found"));
          m[flutter::EncodableValue("gtk")] = flutter::EncodableValue("-");
          if (ver) CoTaskMemFree(ver);
          result->Success(flutter::EncodableValue(m));
        } else {
          result->NotImplemented();
        }
      });
}
