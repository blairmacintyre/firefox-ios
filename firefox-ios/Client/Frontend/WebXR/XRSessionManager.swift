// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import UIKit
import WebKit
import XRKit

/// The browser window an XR session is shown in. Implemented by `BrowserViewController`.
@MainActor
protocol XRSessionHosting: AnyObject {
    /// Presents the permission prompt over the browser.
    func presentXRPrompt(_ viewController: UIViewController)
    /// Presents the session full screen over the browser.
    func presentXRSession(_ viewController: XRSessionViewController)
    /// The session ended and the web view is back in the browser.
    func xrSessionDidEnd()
}

/// What `XRSessionManager` needs from a page's session; `XRPageSession` in the app.
@MainActor
protocol XRManagedSession: AnyObject {
    var cameraView: UIView { get }
    func end(notifyPage: Bool)
    func appDidEnterBackground()
    func appWillEnterForeground()
    func viewportDidChange(to size: CGSize)
    func resetTracking()
    var videoDelayFrames: Int { get set }
    var showsPlanes: Bool { get set }
}

extension XRPageSession: XRManagedSession {}

/// Keeps at most one XR session running across the app, since ARKit allows one camera session per process, and
/// shows it full screen: the camera view behind the page's web view, with the browser UI covered.
@MainActor
final class XRSessionManager {
    static let shared = XRSessionManager()

    private(set) var activeSession: XRManagedSession?
    private(set) var overlay: XRSessionOverlayView?
    private var sessionViewController: XRSessionViewController?
    private weak var activeWebView: WKWebView?
    private weak var activeHost: XRSessionHosting?
    private var webViewState: XRWebViewState?
    private var permissions: XRPermissionStore
    private let prompter: XRPermissionPrompting
    let settings: XRSettings
    private let now: () -> Date
    private var observers: [NSObjectProtocol] = []
    private var trackingMessage: String?
    private var transientMessageTask: Task<Void, Never>?
    private var backgroundedAt: Date?

    init(notificationCenter: NotificationCenter = .default,
         prompter: XRPermissionPrompting = XRSheetPermissionPrompter(),
         defaults: UserDefaults = .standard,
         now: @escaping () -> Date = Date.init) {
        self.prompter = prompter
        self.settings = XRSettings(defaults: defaults)
        self.permissions = XRPermissionStore(defaults: defaults)
        self.now = now
        observers = [
            notificationCenter.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.appDidEnterBackground() }
            },
            notificationCenter.addObserver(
                forName: UIApplication.willEnterForegroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.appWillEnterForeground() }
            }
        ]
    }

    // MARK: - Session lifecycle

    /// Ends any other page's session, then asks the user unless an earlier answer for the origin covers the request.
    func authorization(for request: XRSessionRequest,
                       from session: XRManagedSession,
                       isPrivate: Bool,
                       host: XRSessionHosting?) async -> XRAuthorization {
        if let activeSession, activeSession !== session {
            activeSession.end(notifyPage: true)
        }
        if let remembered = permissions.authorization(for: request, isPrivate: isPrivate) {
            return remembered
        }
        let answer = await prompter.requestAuthorization(for: request, isPrivate: isPrivate, host: host)
        if answer.remember {
            permissions.remember(answer.authorization, for: request, isPrivate: isPrivate)
        }
        return answer.authorization
    }

    // MARK: - Saved permissions

    var savedSites: [XRSavedSite] { permissions.savedSites }

    func forgetSite(_ origin: String) {
        permissions.forget(origin: origin)
    }

    func forgetAllSites() {
        permissions.forgetAll()
    }

    func sessionDidStart(_ session: XRManagedSession, webView: WKWebView, host: XRSessionHosting?) {
        if let activeSession, activeSession !== session {
            activeSession.end(notifyPage: true)
        }
        guard let host else {
            session.end(notifyPage: true)
            return
        }
        let overlay = XRSessionOverlayView(cameraView: session.cameraView)
        overlay.onClose = { [weak self] in self?.endActiveSession() }
        overlay.onMenuGesture = { [weak self] point in self?.showSessionMenu(at: point) }
        session.videoDelayFrames = settings.videoDelayFrames
        overlay.onResize = { [weak session] size in session?.viewportDidChange(to: size) }

        webViewState = XRWebViewState(webView: webView)
        overlay.embed(webView)
        let viewController = XRSessionViewController(overlay: overlay)
        activeSession = session
        activeWebView = webView
        activeHost = host
        self.overlay = overlay
        sessionViewController = viewController
        host.presentXRSession(viewController)
    }

    func sessionDidEnd(_ session: XRManagedSession) {
        guard session === activeSession else { return }
        let host = activeHost
        activeSession = nil
        activeWebView = nil
        activeHost = nil
        trackingMessage = nil
        backgroundedAt = nil
        transientMessageTask?.cancel()
        transientMessageTask = nil
        webViewState?.restore()
        webViewState = nil
        sessionViewController?.end()
        sessionViewController = nil
        overlay = nil
        host?.xrSessionDidEnd()
    }

    func setStatusMessage(_ message: String?, for session: XRManagedSession) {
        guard session === activeSession else { return }
        trackingMessage = message
        if transientMessageTask == nil { overlay?.statusMessage = message }
    }

    // MARK: - Session menu

    /// The items of the menu opened with a three-finger press during a session.
    func sessionMenuItems() -> [XRSessionMenuItem] {
        guard let activeSession else { return [] }
        let surfacesTitle = activeSession.showsPlanes ? XRStrings.menuHideSurfaces : XRStrings.menuShowSurfaces
        return [
            XRSessionMenuItem(title: XRStrings.menuResetTracking, style: .default) { [weak self] in
                self?.resetTracking()
            },
            XRSessionMenuItem(title: surfacesTitle, style: .default) { [weak self] in
                guard let session = self?.activeSession else { return }
                session.showsPlanes.toggle()
            },
            XRSessionMenuItem(title: XRStrings.menuExit, style: .destructive) { [weak self] in
                self?.endActiveSession()
            }
        ]
    }

    func showSessionMenu(at point: CGPoint) {
        guard let sessionViewController, let overlay, sessionViewController.presentedViewController == nil else {
            return
        }
        let menu = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        for item in sessionMenuItems() {
            menu.addAction(UIAlertAction(title: item.title, style: item.style) { _ in item.action() })
        }
        menu.addAction(UIAlertAction(title: XRStrings.cancel, style: .cancel))
        menu.popoverPresentationController?.sourceView = overlay
        menu.popoverPresentationController?.sourceRect = CGRect(origin: point, size: .zero)
        sessionViewController.present(menu, animated: true)
    }

    func resetTracking() {
        guard let activeSession else { return }
        activeSession.resetTracking()
        showTransientMessage(XRStrings.trackingReset)
    }

    private func showTransientMessage(_ message: String) {
        overlay?.statusMessage = message
        transientMessageTask?.cancel()
        transientMessageTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            self.transientMessageTask = nil
            self.overlay?.statusMessage = self.trackingMessage
        }
    }

    /// Ends the running session as if the user stopped it.
    func endActiveSession() {
        activeSession?.end(notifyPage: true)
    }

    // MARK: - App and browser events

    func appDidEnterBackground() {
        guard let activeSession else { return }
        backgroundedAt = now()
        activeSession.appDidEnterBackground()
    }

    /// Resumes the session, or ends it if it spent longer than `XRSettings.backgroundTimeout` in the background.
    func appWillEnterForeground() {
        guard let activeSession else { return }
        let backgroundedAt = self.backgroundedAt
        self.backgroundedAt = nil
        if let backgroundedAt, now().timeIntervalSince(backgroundedAt) >= XRSettings.backgroundTimeout {
            endActiveSession()
        } else {
            activeSession.appWillEnterForeground()
        }
    }

    /// The web view is about to load a new document, so its session cannot continue.
    func webViewWillNavigate(_ webView: WKWebView) {
        guard webView === activeWebView else { return }
        activeSession?.end(notifyPage: false)
    }

    /// The browser restyled `webView`, which makes it opaque again; a running session needs it transparent.
    func webViewWasRestyled(_ webView: WKWebView?) {
        guard let webView, webView === activeWebView else { return }
        webViewState?.webViewWasRestyled()
    }

    /// A tab was selected in `host`; the session ends if it runs in another tab of that window.
    func selectedWebViewDidChange(to webView: WKWebView?, in host: XRSessionHosting) {
        guard host === activeHost, webView !== activeWebView else { return }
        endActiveSession()
    }
}

/// One item of the session menu.
struct XRSessionMenuItem {
    let title: String
    let style: UIAlertAction.Style
    let action: () -> Void
}

/// How the web view looked and where it lived before the session, so it can be put back afterwards.
@MainActor
struct XRWebViewState {
    private struct Appearance {
        let isOpaque: Bool
        let backgroundColor: UIColor?
        let scrollViewBackgroundColor: UIColor?
        let underPageBackgroundColor: UIColor?

        init(of webView: WKWebView) {
            isOpaque = webView.isOpaque
            backgroundColor = webView.backgroundColor
            scrollViewBackgroundColor = webView.scrollView.backgroundColor
            underPageBackgroundColor = webView.underPageBackgroundColor
        }
    }

    private weak var webView: WKWebView?
    private weak var superview: UIView?
    private var appearance: Appearance
    private let bounces: Bool
    private let allowsBackSwipe: Bool
    private let scrolls: Bool
    private let pinchZooms: Bool
    private let allowsLinkPreview: Bool
    private let allowsTextInteraction: Bool
    private let insetAdjustment: UIScrollView.ContentInsetAdjustmentBehavior
    private let obscuredInsets: UIEdgeInsets?
    private let contentOffset: CGPoint

    /// Records the web view's state and makes it transparent so the camera view shows through.
    init(webView: WKWebView) {
        self.webView = webView
        superview = webView.superview
        appearance = Appearance(of: webView)
        bounces = webView.scrollView.bounces
        allowsBackSwipe = webView.allowsBackForwardNavigationGestures
        // The session's own edge swipe ends it; WebKit's back swipe would compete with it and leave the page.
        webView.allowsBackForwardNavigationGestures = false
        // Touches belong to the page during a session: no scrolling, zooming or link previews. The JS layer turns
        // off double-tap zoom, text selection and callouts with CSS.
        scrolls = webView.scrollView.isScrollEnabled
        pinchZooms = webView.scrollView.pinchGestureRecognizer?.isEnabled ?? false
        allowsLinkPreview = webView.allowsLinkPreview
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.pinchGestureRecognizer?.isEnabled = false
        webView.allowsLinkPreview = false
        allowsTextInteraction = webView.configuration.preferences.isTextInteractionEnabled
        webView.configuration.preferences.isTextInteractionEnabled = false
        insetAdjustment = webView.scrollView.contentInsetAdjustmentBehavior
        contentOffset = webView.scrollView.contentOffset
        if #available(iOS 26.0, *) {
            obscuredInsets = webView.obscuredContentInsets
            webView.obscuredContentInsets = .zero
        } else {
            obscuredInsets = nil
        }
        webView.scrollView.bounces = false
        // The page must fill the screen like the camera view, including the safe areas, or the graphics are
        // clipped and drawn with a different projection than the video.
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        // An offset left from the browser's insets would push the page down from the top edge.
        webView.scrollView.contentOffset = .zero
        Self.makeTransparent(webView)
    }

    /// The browser restyled the web view (theme change, return from background): keep the new style for
    /// `restore()` and make the web view transparent again.
    mutating func webViewWasRestyled() {
        guard let webView else { return }
        appearance = Appearance(of: webView)
        Self.makeTransparent(webView)
    }

    func restore() {
        guard let webView else { return }
        webView.isOpaque = appearance.isOpaque
        webView.backgroundColor = appearance.backgroundColor
        webView.scrollView.backgroundColor = appearance.scrollViewBackgroundColor
        webView.underPageBackgroundColor = appearance.underPageBackgroundColor
        webView.scrollView.bounces = bounces
        webView.allowsBackForwardNavigationGestures = allowsBackSwipe
        webView.scrollView.isScrollEnabled = scrolls
        webView.scrollView.pinchGestureRecognizer?.isEnabled = pinchZooms
        webView.allowsLinkPreview = allowsLinkPreview
        webView.configuration.preferences.isTextInteractionEnabled = allowsTextInteraction
        webView.scrollView.contentInsetAdjustmentBehavior = insetAdjustment
        if #available(iOS 26.0, *), let obscuredInsets {
            webView.obscuredContentInsets = obscuredInsets
        }
        webView.removeFromSuperview()
        guard let superview else { return }
        superview.addSubview(webView)
        webView.pinToSuperview()
        superview.layoutIfNeeded()
        webView.scrollView.contentOffset = contentOffset
    }

    private static func makeTransparent(_ webView: WKWebView) {
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.underPageBackgroundColor = .clear
    }
}
