// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Shared
import WebKit
import XRKit

/// Receives a tab's WebXR bridge messages from the page world and runs the tab's `XRPageSession`.
@MainActor
final class XRContentScript: TabContentScript {
    /// Posted by `WebXRStub.js` on the page's first `requestSession`.
    static let loadPolyfillMessage = "xrLoadPolyfill"

    static var messageHandlerNames: [String] {
        [loadPolyfillMessage, XRPageSession.messageHandlerName]
    }

    private weak var tab: Tab?
    private weak var host: XRSessionHosting?
    private let manager: XRSessionManager
    private var session: XRPageSession?

    init(tab: Tab, host: XRSessionHosting?, manager: XRSessionManager = .shared) {
        self.tab = tab
        self.host = host
        self.manager = manager
    }

    static func name() -> String {
        return "WebXR"
    }

    func scriptMessageHandlerNames() -> [String]? {
        return Self.messageHandlerNames
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceiveScriptMessage message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame,
              let webView = tab?.webView,
              message.webView === webView
        else { return }
        if message.name == Self.loadPolyfillMessage {
            XRUserScripts.loadPolyfill(into: webView)
            return
        }
        pageSession(for: webView)?.handleMessage(named: message.name, body: message.body)
    }

    func prepareForDeinit() {
        session?.end(notifyPage: false)
        session = nil
    }

    private func pageSession(for webView: TabWebView) -> XRPageSession? {
        if let session { return session }
        guard XRPageSession.isSupported else { return nil }
        let session = XRPageSession(evaluator: webView, origin: { [weak webView] in webView?.url })
        session?.delegate = self
        self.session = session
        return session
    }
}

extension XRContentScript: XRPageSessionDelegate {
    func pageSession(_ session: XRPageSession, authorizationFor request: XRSessionRequest) async -> XRAuthorization {
        return await manager.authorization(
            for: request,
            from: session,
            isPrivate: tab?.isPrivate ?? false,
            host: host
        )
    }

    func pageSessionDidStart(_ session: XRPageSession) {
        guard let webView = tab?.webView else {
            session.end(notifyPage: false)
            return
        }
        manager.sessionDidStart(session, webView: webView, host: host)
    }

    func pageSessionDidEnd(_ session: XRPageSession) {
        manager.sessionDidEnd(session)
    }

    func pageSession(_ session: XRPageSession, didUpdateStatusMessage message: String?) {
        manager.setStatusMessage(message, for: session)
    }
}

extension TabWebView: XRScriptEvaluator {
    func evaluateXRScript(_ script: String) {
        evaluateJavaScript(script, in: nil, in: .page, completionHandler: nil)
    }
}

/// The WebXR scripts bundled with the app: the page stub injected into every main frame, and the polyfill it loads.
@MainActor
enum XRUserScripts {
    /// Defined by `WebXRStub.js` while the polyfill loads.
    static let polyfillLoadedCallback = "__webxrBrowserPolyfillLoaded"

    static let stub: WKUserScript? = {
        guard let source = bundledSource(named: "WebXRStub") else { return nil }
        let supported = XRPageSession.isSupported ? "true" : "false"
        return WKUserScript.createInPageContentWorld(
            source: source.replacingOccurrences(of: "__WEBXR_SUPPORTED__", with: supported),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
    }()

    /// The JavaScript that implements WebXR in pages (`WebXRLayer.js`, from webxr-ios-js `webxr2026`). Ends with
    /// `true` so the evaluation result is always one WebKit can return.
    static func layerSource() -> String? {
        bundledSource(named: "WebXRLayer").map { $0 + "\n;true;" }
    }

    static func loadPolyfill(into webView: WKWebView) {
        guard let polyfillSource = layerSource() else {
            finishLoading(in: webView, succeeded: false)
            return
        }
        webView.evaluateJavaScript(polyfillSource, in: nil, in: .page) { [weak webView] result in
            guard let webView else { return }
            if case .success = result {
                finishLoading(in: webView, succeeded: true)
            } else {
                finishLoading(in: webView, succeeded: false)
            }
        }
    }

    static func polyfillLoadedScript(succeeded: Bool) -> String {
        let callback = "window.\(polyfillLoadedCallback)"
        return "if (typeof \(callback) === 'function') { \(callback)(\(succeeded)); }"
    }

    private static func finishLoading(in webView: WKWebView, succeeded: Bool) {
        webView.evaluateJavaScript(polyfillLoadedScript(succeeded: succeeded), in: nil, in: .page, completionHandler: nil)
    }

    private static func bundledSource(named name: String) -> String? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "js") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}
