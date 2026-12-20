// Netline macOS engine: WKWebView (Apple WebKit — not Chromium) behind the
// "netline/desktop_engine" method channel, the same contract as Linux
// WebKitGTK and Windows WebView2 (see lib/desktop/engine.dart).
//
// This file is appended to the CI-generated macos/Runner/MainFlutterWindow.swift
// by packaging/macos/inject.py, which also adds `import WebKit` /
// `import Network` and the attach call. One WKWebView per tab, added as a
// subview of the Flutter view and kept on the rectangle Dart reports via
// setBounds (geometry sync, mirroring the Linux GtkFixed approach).
import Network

final class NetlineEngine: NSObject, WKNavigationDelegate, WKUIDelegate,
    WKDownloadDelegate {
  static let shared = NetlineEngine()

  private weak var window: NSWindow?
  private weak var hostView: NSView?
  private var channel: FlutterMethodChannel?
  private var tabs: [Int: WKWebView] = [:]
  private var pendingUrls: [Int: String] = [:]
  private var activeId = -1
  private var bounds = NSRect.zero
  private var boundsVisible = false
  private var shieldOn = false
  private var shieldDomains: [String] = []
  private var ruleList: WKContentRuleList?
  private var proxyUri = ""
  private var killSwitch = false
  private var tlsAllowedHosts: Set<String> = []
  private var downloadPaths: [ObjectIdentifier: URL] = [:]

  func attach(window: NSWindow, controller: FlutterViewController) {
    self.window = window
    self.hostView = controller.view
    let ch = FlutterMethodChannel(
      name: "netline/desktop_engine",
      binaryMessenger: controller.engine.binaryMessenger)
    channel = ch
    ch.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  private func sendEvent(_ type: String, _ id: Int,
                         _ extra: [String: Any] = [:]) {
    var m: [String: Any] = ["type": type, "id": id]
    for (k, v) in extra { m[k] = v }
    channel?.invokeMethod("event", arguments: m)
  }

  private func tabId(of webView: WKWebView) -> Int {
    tabs.first(where: { $0.value === webView })?.key ?? -1
  }

  private func applyBounds() {
    guard let host = hostView else { return }
    for (id, wv) in tabs {
      let visible = id == activeId && boundsVisible
      wv.isHidden = !visible
      if visible {
        // Dart reports top-left logical coordinates. NSView is bottom-left
        // unless flipped (FlutterView is flipped); handle both.
        let y = host.isFlipped
          ? bounds.origin.y
          : host.bounds.height - bounds.origin.y - bounds.height
        wv.frame = NSRect(x: bounds.origin.x, y: y,
                          width: bounds.width, height: bounds.height)
      }
    }
  }

  private func makeWebView() -> WKWebView {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .default()
    if shieldOn, let ruleList {
      config.userContentController.add(ruleList)
    }
    applyProxy(to: config.websiteDataStore)
    let wv = WKWebView(frame: .zero, configuration: config)
    wv.navigationDelegate = self
    wv.uiDelegate = self
    wv.allowsBackForwardNavigationGestures = true
    hostView?.addSubview(wv)
    return wv
  }

  private func applyProxy(to store: WKWebsiteDataStore) {
    // Per-webview proxy needs macOS 14+; older systems have no API for it.
    guard #available(macOS 14.0, *) else { return }
    if proxyUri.isEmpty {
      store.proxyConfigurations = []
      return
    }
    guard let url = URL(string: proxyUri), let host = url.host,
          let port = url.port,
          let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else { return }
    let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: nwPort)
    if url.scheme == "socks5" || url.scheme == "socks" {
      store.proxyConfigurations = [ProxyConfiguration(socksv5Proxy: endpoint)]
    } else {
      store.proxyConfigurations = [ProxyConfiguration(httpCONNECTProxy: endpoint)]
    }
  }

  private func rebuildShield() {
    guard shieldOn, !shieldDomains.isEmpty else {
      ruleList = nil
      for wv in tabs.values {
        wv.configuration.userContentController.removeAllContentRuleLists()
      }
      sendEvent("shieldReady", -1, ["ok": true])
      return
    }
    // One rule with if-domain matching covers every blocklisted domain and
    // its subdomains ("*domain" in WebKit content-blocker syntax).
    let domains = shieldDomains.map { "\"*\($0)\"" }.joined(separator: ",")
    let json = """
      [{"trigger":{"url-filter":".*","if-domain":[\(domains)]},\
      "action":{"type":"block"}}]
      """
    WKContentRuleListStore.default().compileContentRuleList(
      forIdentifier: "netline-shield", encodedContentRuleList: json
    ) { [weak self] list, error in
      guard let self else { return }
      self.ruleList = list
      for wv in self.tabs.values {
        let ucc = wv.configuration.userContentController
        ucc.removeAllContentRuleLists()
        if let list { ucc.add(list) }
      }
      self.sendEvent("shieldReady", -1, ["ok": list != nil])
    }
  }

  private func sendNav(_ wv: WKWebView, loading: Bool) {
    sendEvent("nav", tabId(of: wv), [
      "url": wv.url?.absoluteString ?? "",
      "title": wv.title ?? "",
      "canBack": wv.canGoBack,
      "canForward": wv.canGoForward,
      "loading": loading,
      "progress": loading ? wv.estimatedProgress : 1.0,
    ])
  }

  // MARK: - Method channel

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    let id = (args["id"] as? NSNumber)?.intValue ?? -1
    switch call.method {
    case "createTab":
      if tabs[id] == nil { tabs[id] = makeWebView() }
      if let url = args["url"] as? String, !url.isEmpty {
        load(id: id, url: url)
      }
      applyBounds()
      result(nil)
    case "closeTab":
      tabs[id]?.removeFromSuperview()
      tabs[id] = nil
      pendingUrls[id] = nil
      result(nil)
    case "setActiveTab":
      activeId = id
      applyBounds()
      result(nil)
    case "loadUrl":
      load(id: id, url: args["url"] as? String ?? "")
      result(nil)
    case "goBack":
      tabs[id]?.goBack(); result(nil)
    case "goForward":
      tabs[id]?.goForward(); result(nil)
    case "reload":
      if (args["bypassCache"] as? Bool) == true {
        tabs[id]?.reloadFromOrigin()
      } else {
        tabs[id]?.reload()
      }
      result(nil)
    case "stop":
      tabs[id]?.stopLoading(); result(nil)
    case "setBounds":
      bounds = NSRect(
        x: (args["x"] as? NSNumber)?.doubleValue ?? 0,
        y: (args["y"] as? NSNumber)?.doubleValue ?? 0,
        width: (args["width"] as? NSNumber)?.doubleValue ?? 0,
        height: (args["height"] as? NSNumber)?.doubleValue ?? 0)
      boundsVisible = (args["visible"] as? Bool) ?? false
      applyBounds()
      result(nil)
    case "setZoom":
      tabs[id]?.pageZoom = CGFloat((args["zoom"] as? NSNumber)?.doubleValue ?? 1)
      result(nil)
    case "find":
      let query = args["query"] as? String ?? ""
      guard let wv = tabs[id], !query.isEmpty else { result(nil); return }
      let config = WKFindConfiguration()
      config.backwards = !((args["forward"] as? Bool) ?? true)
      // WKWebView find reports only found/not-found, no total count.
      wv.find(query, configuration: config) { [weak self] found in
        self?.sendEvent("findResult", id, ["count": found.matchFound ? 1 : 0])
      }
      result(nil)
    case "findStop":
      tabs[id]?.evaluateJavaScript("window.getSelection().removeAllRanges()")
      result(nil)
    case "setShield":
      shieldOn = (args["enabled"] as? Bool) ?? false
      shieldDomains = (args["domains"] as? [String] ?? []).map { $0.lowercased() }
      rebuildShield()
      result(nil)
    case "setProxy":
      proxyUri = args["uri"] as? String ?? ""
      applyProxy(to: .default())
      result(nil)
    case "setKillSwitch":
      killSwitch = (args["enabled"] as? Bool) ?? false
      result(nil)
    case "evaluateJs":
      guard let wv = tabs[id] else { result(nil); return }
      wv.evaluateJavaScript(args["script"] as? String ?? "") { value, _ in
        result(value.map { String(describing: $0) })
      }
    case "toggleFullscreen":
      window?.toggleFullScreen(nil)
      result(nil)
    case "printPage":
      guard let wv = tabs[id], let window else {
        result(FlutterError(code: "noTab", message: "No active web view.",
                            details: nil))
        return
      }
      let op = wv.printOperation(with: NSPrintInfo.shared)
      op.showsPrintPanel = true
      op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
      result(nil)
    case "showInspector":
      // WKWebView has no public inspector API (private _developerExtrasEnabled
      // is not used). Say so instead of faking the button.
      result(FlutterError(code: "notImplemented",
                          message: "Web Inspector is not available via public WKWebView API.",
                          details: nil))
    case "clearBrowsingData":
      WKWebsiteDataStore.default().removeData(
        ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
        modifiedSince: .distantPast) { result(nil) }
    case "allowTlsForHost":
      if let host = tabs[id]?.url?.host {
        tlsAllowedHosts.insert(host)
        tabs[id]?.reload()
      }
      result(nil)
    case "getVersions":
      result([
        "webkit": "WKWebView (system WebKit, macOS \(ProcessInfo.processInfo.operatingSystemVersionString))",
        "gtk": "-",
      ])
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func load(id: Int, url: String) {
    guard let u = URL(string: url) else { return }
    if let wv = tabs[id] {
      wv.load(URLRequest(url: u))
    } else {
      pendingUrls[id] = url
    }
  }

  // MARK: - WKNavigationDelegate

  func webView(_ webView: WKWebView,
               decidePolicyFor navigationAction: WKNavigationAction,
               decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    if killSwitch && proxyUri.isEmpty {
      sendEvent("blocked", tabId(of: webView), ["reason": "killSwitch"])
      decisionHandler(.cancel)
      return
    }
    if navigationAction.shouldPerformDownload {
      decisionHandler(.download)
      return
    }
    decisionHandler(.allow)
  }

  func webView(_ webView: WKWebView,
               navigationAction: WKNavigationAction,
               didBecome download: WKDownload) {
    download.delegate = self
  }

  func webView(_ webView: WKWebView,
               navigationResponse: WKNavigationResponse,
               didBecome download: WKDownload) {
    download.delegate = self
  }

  func webView(_ webView: WKWebView,
               didStartProvisionalNavigation navigation: WKNavigation!) {
    sendNav(webView, loading: true)
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    sendNav(webView, loading: false)
    sendEvent("loadFinished", tabId(of: webView), [
      "url": webView.url?.absoluteString ?? "",
      "title": webView.title ?? "",
    ])
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!,
               withError error: Error) {
    sendEvent("loadFailed", tabId(of: webView),
              ["error": error.localizedDescription])
  }

  func webView(_ webView: WKWebView,
               didFailProvisionalNavigation navigation: WKNavigation!,
               withError error: Error) {
    let ns = error as NSError
    if ns.code == NSURLErrorCancelled { return }
    if ns.code == NSURLErrorServerCertificateUntrusted ||
       ns.code == NSURLErrorSecureConnectionFailed {
      sendEvent("tlsError", tabId(of: webView),
                ["host": webView.url?.host ?? ""])
    }
    sendEvent("loadFailed", tabId(of: webView),
              ["error": error.localizedDescription])
  }

  func webView(_ webView: WKWebView,
               didReceive challenge: URLAuthenticationChallenge,
               completionHandler: @escaping (URLSession.AuthChallengeDisposition,
                                             URLCredential?) -> Void) {
    if challenge.protectionSpace.authenticationMethod ==
        NSURLAuthenticationMethodServerTrust,
       tlsAllowedHosts.contains(challenge.protectionSpace.host),
       let trust = challenge.protectionSpace.serverTrust {
      completionHandler(.useCredential, URLCredential(trust: trust))
    } else {
      completionHandler(.performDefaultHandling, nil)
    }
  }

  // MARK: - WKUIDelegate

  func webView(_ webView: WKWebView,
               createWebViewWith configuration: WKWebViewConfiguration,
               for navigationAction: WKNavigationAction,
               windowFeatures: WKWindowFeatures) -> WKWebView? {
    if let url = navigationAction.request.url {
      sendEvent("newTab", tabId(of: webView), ["url": url.absoluteString])
    }
    return nil
  }

  @available(macOS 12.0, *)
  func webView(_ webView: WKWebView,
               requestMediaCapturePermissionFor origin: WKSecurityOrigin,
               initiatedByFrame frame: WKFrameInfo,
               type: WKMediaCaptureType,
               decisionHandler: @escaping (WKPermissionDecision) -> Void) {
    // Deny by default, like the Linux runner; Dart shows a notice.
    decisionHandler(.deny)
    sendEvent("permissionDenied", tabId(of: webView))
  }

  // MARK: - WKDownloadDelegate

  func download(_ download: WKDownload,
                decideDestinationUsing response: URLResponse,
                suggestedFilename: String,
                completionHandler: @escaping (URL?) -> Void) {
    let dir = FileManager.default.urls(for: .downloadsDirectory,
                                       in: .userDomainMask).first
      ?? FileManager.default.temporaryDirectory
    var dest = dir.appendingPathComponent(suggestedFilename)
    var n = 1
    while FileManager.default.fileExists(atPath: dest.path) {
      let ext = dest.pathExtension
      let base = dest.deletingPathExtension().lastPathComponent
      dest = dir.appendingPathComponent(
        ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)")
      n += 1
    }
    downloadPaths[ObjectIdentifier(download)] = dest
    sendEvent("download", activeId, [
      "state": "started", "path": dest.path, "filename": dest.lastPathComponent,
    ])
    completionHandler(dest)
  }

  func downloadDidFinish(_ download: WKDownload) {
    let dest = downloadPaths.removeValue(forKey: ObjectIdentifier(download))
    sendEvent("download", activeId, [
      "state": "finished", "path": dest?.path ?? "",
      "filename": dest?.lastPathComponent ?? "",
    ])
  }

  func download(_ download: WKDownload, didFailWithError error: Error,
                resumeData: Data?) {
    let dest = downloadPaths.removeValue(forKey: ObjectIdentifier(download))
    sendEvent("download", activeId, [
      "state": "failed", "path": dest?.path ?? "",
      "filename": dest?.lastPathComponent ?? "",
    ])
  }
}
