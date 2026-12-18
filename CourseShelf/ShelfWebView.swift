import SwiftUI
import WebKit
import ShelfCore

// 課架網頁殼：網頁要前往 /v/<id>（播放頁）時改叫原生播放畫面。
// 網頁是單頁程式，換頁用 history.pushState，不會觸發 WKWebView 的導覽事件，所以在網頁裡攔。
// 網頁顯示原生下載摘要，/saved 改開 App 自己的已下載清單。
private let interceptScript = """
(function () {
  function play(url) {
    try {
      var u = new URL(url, location.href);
      var m = u.origin === location.origin && u.pathname.match(/^\\/v\\/([^\\/?#]+)\\/?$/);
      if (!m) return false;
      window.webkit.messageHandlers.play.postMessage({ id: decodeURIComponent(m[1]), t: u.searchParams.get('t') });
      return true;
    } catch (e) { return false; }
  }
  function saved(url) {
    try {
      var u = new URL(url, location.href);
      if (u.origin !== location.origin || !/^\\/saved\\/?$/.test(u.pathname)) return false;
      window.webkit.messageHandlers.route.postMessage({ path: '/saved' });
      return true;
    } catch (e) { return false; }
  }
  function route() {
    try { window.webkit.messageHandlers.route.postMessage({ path: location.pathname }); } catch (e) {}
  }
  var push = history.pushState;
  history.pushState = function (state, title, url) {
    if (url && (play(url) || saved(url))) return;
    push.apply(this, arguments);
    route();
  };
  var replace = history.replaceState;
  history.replaceState = function () {
    replace.apply(this, arguments);
    route();
  };
  window.addEventListener('popstate', route);
  if (play(location.href) || saved(location.href)) history.replaceState(null, '', '/');
  else route();
})();
"""

struct ShelfWebView: UIViewRepresentable {
    static let uiTestClick = Notification.Name("ShelfWebView.uiTestClick")
    // 播放畫面的「這門課的清單」：object 是課程代號
    static let openCourse = Notification.Name("ShelfWebView.openCourse")
    let reloadToken: Int
    let savedJSON: String
    let onPlay: (PlayRequest) -> Void
    let onCourse: (String?) -> Void
    let onSaved: () -> Void
    let onOffline: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPlay: onPlay, onCourse: onCourse, onSaved: onSaved, onOffline: onOffline) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        context.coordinator.installScripts(on: config.userContentController, savedJSON: savedJSON)
        config.userContentController.add(context.coordinator, name: "play")
        config.userContentController.add(context.coordinator, name: "route")
        let view = WKWebView(frame: .zero, configuration: config)
        view.accessibilityIdentifier = "shelf.web"
        view.navigationDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        view.scrollView.refreshControl = UIRefreshControl()
        view.scrollView.refreshControl?.addTarget(context.coordinator, action: #selector(Coordinator.refresh(_:)), for: .valueChanged)
        context.coordinator.webView = view
        context.coordinator.lastToken = reloadToken
        context.coordinator.lastSavedJSON = savedJSON
        view.load(URLRequest(url: Shelf.base))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.onPlay = onPlay
        context.coordinator.onCourse = onCourse
        context.coordinator.onSaved = onSaved
        context.coordinator.onOffline = onOffline
        let changed = context.coordinator.lastSavedJSON != savedJSON
        if changed {
            context.coordinator.lastSavedJSON = savedJSON
            context.coordinator.installScripts(on: view.configuration.userContentController, savedJSON: savedJSON)
        }
        // 關掉播放畫面後重新整理，首頁的進度才會跟上
        if context.coordinator.lastToken != reloadToken {
            context.coordinator.lastToken = reloadToken
            if view.url == nil {
                view.load(URLRequest(url: Shelf.base))
            } else {
                view.reload()
            }
        } else if changed {
            context.coordinator.push(view)
        }
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var onPlay: (PlayRequest) -> Void
        var onCourse: (String?) -> Void
        var onSaved: () -> Void
        var onOffline: () -> Void
        weak var webView: WKWebView?
        var lastToken = 0
        var lastSavedJSON = "[]"

        func installScripts(on controller: WKUserContentController, savedJSON: String) {
            controller.removeAllUserScripts()
            if let origin = NativeSavedScript.origin(of: Shelf.base) {
                let data = NativeSavedScript.documentStartScript(json: savedJSON, origin: origin)
                controller.addUserScript(WKUserScript(source: data, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            }
            controller.addUserScript(WKUserScript(source: interceptScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }

        func push(_ view: WKWebView) {
            guard let url = view.url, let origin = NativeSavedScript.origin(of: Shelf.base),
                  NativeSavedScript.origin(of: url) == origin else { return }
            view.callAsyncJavaScript("""
                const v = JSON.parse(json);
                window.__shelfNativeSaved = v;
                if (window.__shelfSetNativeSaved) window.__shelfSetNativeSaved(v);
                """, arguments: ["json": lastSavedJSON], in: nil, in: .page)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            push(webView)
        }

        init(onPlay: @escaping (PlayRequest) -> Void,
             onCourse: @escaping (String?) -> Void, onSaved: @escaping () -> Void, onOffline: @escaping () -> Void) {
            self.onPlay = onPlay
            self.onCourse = onCourse
            self.onSaved = onSaved
            self.onOffline = onOffline
            super.init()
            // 網頁是單頁程式：改網址後送 popstate，網頁的路由就會換頁（不重新載入）
            NotificationCenter.default.addObserver(forName: ShelfWebView.openCourse, object: nil, queue: .main) { [weak self] note in
                guard let id = note.object as? String, !id.isEmpty else { return }
                MainActor.assumeIsolated {
                    self?.webView?.callAsyncJavaScript("""
                        const p = '/c/' + encodeURIComponent(id);
                        if (location.pathname !== p) {
                          history.pushState(null, '', p);
                          window.scrollTo(0, 0);
                          dispatchEvent(new PopStateEvent('popstate'));
                        }
                        """, arguments: ["id": id], in: nil, in: .page)
                }
            }
            // 自動操作測試用：Vision Pro 模擬器的測試程式點不到網頁裡的連結，改由網頁自己點第 n 支不同的影片
            if uiTestHooks {
                NotificationCenter.default.addObserver(forName: ShelfWebView.uiTestClick, object: nil, queue: .main) { [weak self] note in
                    guard let n = note.object as? Int else { return }
                    let selector = note.userInfo?["course"] as? Bool == true ? "a[href^=\"/c/\"]" : "a[href*=\"/v/\"]"
                    let js = "(function(){var seen=[],as=document.querySelectorAll('\(selector)');for(var i=0;i<as.length;i++){var h=as[i].getAttribute('href').split('?')[0];if(seen.indexOf(h)<0){seen.push(h);if(seen.length==\(n + 1)){as[i].click();return h}}}return null})()"
                    MainActor.assumeIsolated { self?.webView?.evaluateJavaScript(js) }
                }
            }
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            // 只收課架網頁本身送來的訊息；影片代號不能帶斜線或 ..，免得拼出別的網址
            let origin = message.frameInfo.securityOrigin
            guard message.frameInfo.isMainFrame, origin.protocol == Shelf.base.scheme, origin.host == Shelf.base.host,
                  origin.port == (Shelf.base.port ?? 0),
                  let body = message.body as? [String: Any] else { return }
            if message.name == "route" {
                if body["path"] as? String == "/saved" { return onSaved() }
                guard let path = body["path"] as? String,
                      let match = path.wholeMatch(of: #/^/c/([^/?#]+)/?$/#),
                      let id = String(match.1).removingPercentEncoding,
                      !id.contains("/"), !id.contains("..") else { return onCourse(nil) }
                return onCourse(id)
            }
            guard let id = body["id"] as? String,
                  !id.isEmpty, !id.contains("/"), !id.contains("..") else { return }
            let at = (body["t"] as? String).flatMap(Double.init)
            onPlay(PlayRequest(id: id, at: at))
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            handleNavigationError(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            handleNavigationError(error)
        }

        private func handleNavigationError(_ error: Error) {
            let nsError = error as NSError
            guard nsError.domain == NSURLErrorDomain else { return }
            switch URLError.Code(rawValue: nsError.code) {
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
                 .timedOut, .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed:
                onOffline()
            default: break
            }
        }

        @objc func refresh(_ control: UIRefreshControl) {
            if webView?.url == nil {
                webView?.load(URLRequest(url: Shelf.base))
            } else {
                webView?.reload()
            }
            control.endRefreshing()
        }
    }
}
