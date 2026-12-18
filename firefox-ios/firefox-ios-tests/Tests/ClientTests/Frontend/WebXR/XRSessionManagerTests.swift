// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import WebKit
import XCTest
import XRKit

@testable import Client

@MainActor
final class XRSessionManagerTests: XCTestCase {
    private var notificationCenter: NotificationCenter!
    private var prompter: MockXRPermissionPrompter!
    private var host: MockXRSessionHost!
    private var subject: XRSessionManager!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        notificationCenter = NotificationCenter()
        prompter = MockXRPermissionPrompter()
        host = MockXRSessionHost()
        defaults = UserDefaults(suiteName: "XRSessionManagerTests")
        defaults.removePersistentDomain(forName: "XRSessionManagerTests")
        subject = XRSessionManager(notificationCenter: notificationCenter, prompter: prompter, defaults: defaults)
    }

    override func tearDown() {
        subject = nil
        defaults.removePersistentDomain(forName: "XRSessionManagerTests")
        defaults = nil
        host = nil
        prompter = nil
        notificationCenter = nil
        super.tearDown()
    }

    // MARK: - authorization

    func test_authorization_firstRequest_asksUser() async {
        prompter.answer = .worldSensing
        let session = MockXRSession(manager: subject)

        let granted = await subject.authorization(for: request(.worldSensing), from: session, isPrivate: false, host: host)

        XCTAssertEqual(granted, .worldSensing)
        XCTAssertEqual(prompter.requests.count, 1)
    }

    func test_authorization_repeatedRequest_usesRememberedAnswer() async {
        prompter.answer = .minimal
        let session = MockXRSession(manager: subject)
        _ = await subject.authorization(for: request(.minimal), from: session, isPrivate: false, host: host)

        let granted = await subject.authorization(for: request(.minimal), from: session, isPrivate: false, host: host)

        XCTAssertEqual(granted, .minimal)
        XCTAssertEqual(prompter.requests.count, 1)
    }

    func test_authorization_fromAnotherPage_endsActiveSession() async {
        let active = MockXRSession(manager: subject)
        subject.sessionDidStart(active, webView: WKWebView(), host: host)

        _ = await subject.authorization(
            for: request(.minimal),
            from: MockXRSession(manager: subject),
            isPrivate: false,
            host: host
        )

        XCTAssertEqual(active.endCalls, [true])
        XCTAssertNil(subject.activeSession)
    }

    // MARK: - sessionDidStart / sessionDidEnd

    func test_sessionDidStart_presentsOverlayAndEmbedsTransparentWebView() {
        let (webView, container) = makeWebViewInContainer()
        let session = MockXRSession(manager: subject)

        subject.sessionDidStart(session, webView: webView, host: host)

        let overlay = subject.overlay
        XCTAssertTrue(host.presentedSessions.last?.overlay === overlay)
        XCTAssertTrue(webView.superview === overlay)
        XCTAssertTrue(session.cameraView.superview === overlay)
        XCTAssertFalse(webView.isOpaque)
        XCTAssertFalse(container.subviews.contains(webView))
    }

    func test_sessionDidStart_withoutHost_endsSession() {
        let session = MockXRSession(manager: subject)

        subject.sessionDidStart(session, webView: WKWebView(), host: nil)

        XCTAssertEqual(session.endCalls, [true])
        XCTAssertNil(subject.overlay)
    }

    func test_sessionDidEnd_restoresWebView() {
        let (webView, container) = makeWebViewInContainer()
        webView.isOpaque = true
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: webView, host: host)

        session.end(notifyPage: true)

        XCTAssertTrue(webView.superview === container)
        XCTAssertTrue(webView.isOpaque)
        XCTAssertNil(subject.overlay)
        XCTAssertEqual(host.presentedSessions.last?.hasEnded, true)
    }

    func test_webViewWasRestyled_duringSession_keepsWebViewTransparent() {
        let webView = WKWebView()
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: webView, host: host)
        webView.isOpaque = true
        webView.backgroundColor = .white

        subject.webViewWasRestyled(webView)

        XCTAssertFalse(webView.isOpaque)
        XCTAssertEqual(webView.backgroundColor, .clear)
    }

    func test_webViewWasRestyled_duringSession_isRestoredWhenSessionEnds() {
        let (webView, _) = makeWebViewInContainer()
        webView.backgroundColor = .white
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: webView, host: host)
        webView.isOpaque = true
        webView.backgroundColor = .black
        subject.webViewWasRestyled(webView)

        session.end(notifyPage: true)

        XCTAssertTrue(webView.isOpaque)
        XCTAssertEqual(webView.backgroundColor, .black)
    }

    func test_webViewWasRestyled_otherWebView_isIgnored() {
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: WKWebView(), host: host)
        let other = WKWebView()
        other.isOpaque = true

        subject.webViewWasRestyled(other)

        XCTAssertTrue(other.isOpaque)
    }

    func test_sessionDidEnd_forInactiveSession_isIgnored() {
        let active = MockXRSession(manager: subject)
        subject.sessionDidStart(active, webView: WKWebView(), host: host)

        subject.sessionDidEnd(MockXRSession(manager: subject))

        XCTAssertTrue(subject.activeSession === active)
        XCTAssertNotNil(subject.overlay)
    }

    func test_setStatusMessage_showsOnOverlay() {
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: WKWebView(), host: host)

        subject.setStatusMessage("Move your device", for: session)

        XCTAssertEqual(subject.overlay?.statusMessage, "Move your device")
    }

    func test_sessionDidStart_embedsWebViewWithoutSafeAreaInsets() {
        let webView = WKWebView()
        let session = MockXRSession(manager: subject)

        subject.sessionDidStart(session, webView: webView, host: host)

        XCTAssertEqual(webView.scrollView.contentInsetAdjustmentBehavior, .never)
    }

    func test_sessionDidEnd_restoresInsetAdjustment() {
        let (webView, _) = makeWebViewInContainer()
        webView.scrollView.contentInsetAdjustmentBehavior = .always
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: webView, host: host)

        session.end(notifyPage: true)

        XCTAssertEqual(webView.scrollView.contentInsetAdjustmentBehavior, .always)
    }

    func test_sessionDidStart_clearsScrollOffsetFromBrowserInsets() {
        let webView = WKWebView()
        webView.scrollView.contentOffset = CGPoint(x: 0, y: -59)
        let session = MockXRSession(manager: subject)

        subject.sessionDidStart(session, webView: webView, host: host)

        XCTAssertEqual(webView.scrollView.contentOffset, .zero)
    }

    func test_sessionDidEnd_tellsHost() {
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: WKWebView(), host: host)

        session.end(notifyPage: true)

        XCTAssertEqual(host.sessionDidEndCount, 1)
    }

    func test_overlayEscape_endsSession() {
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: WKWebView(), host: host)

        XCTAssertEqual(subject.overlay?.accessibilityPerformEscape(), true)

        XCTAssertNil(subject.activeSession)
    }

    func test_session_turnsOffBackSwipeAndRestoresIt() {
        let (webView, _) = makeWebViewInContainer()
        webView.allowsBackForwardNavigationGestures = true
        let session = MockXRSession(manager: subject)

        subject.sessionDidStart(session, webView: webView, host: host)
        XCTAssertFalse(webView.allowsBackForwardNavigationGestures)

        session.end(notifyPage: true)
        XCTAssertTrue(webView.allowsBackForwardNavigationGestures)
    }

    func test_session_turnsOffPageGesturesAndRestoresThem() {
        let (webView, _) = makeWebViewInContainer()
        webView.allowsLinkPreview = true
        let session = MockXRSession(manager: subject)

        subject.sessionDidStart(session, webView: webView, host: host)
        XCTAssertFalse(webView.scrollView.isScrollEnabled)
        XCTAssertFalse(webView.allowsLinkPreview)
        XCTAssertFalse(webView.configuration.preferences.isTextInteractionEnabled)
        XCTAssertNotEqual(webView.scrollView.pinchGestureRecognizer?.isEnabled, true)

        session.end(notifyPage: true)
        XCTAssertTrue(webView.scrollView.isScrollEnabled)
        XCTAssertTrue(webView.allowsLinkPreview)
        XCTAssertTrue(webView.configuration.preferences.isTextInteractionEnabled)
    }

    func test_edgeSwipe_needsMostlyHorizontalTravel() {
        XCTAssertTrue(XRSessionOverlayView.isCompletedEdgeSwipe(translation: CGPoint(x: 100, y: 20)))
        XCTAssertFalse(XRSessionOverlayView.isCompletedEdgeSwipe(translation: CGPoint(x: 40, y: 0)))
        XCTAssertFalse(XRSessionOverlayView.isCompletedEdgeSwipe(translation: CGPoint(x: 100, y: 150)))
    }

    // MARK: - Video delay

    func test_sessionDidStart_appliesDefaultVideoDelay() {
        let session = MockXRSession(manager: subject)

        subject.sessionDidStart(session, webView: WKWebView(), host: host)

        XCTAssertEqual(session.videoDelayFrames, XRSessionManager.defaultVideoDelayFrames)
    }

    func test_cycleVideoDelay_stepsWrapsAndRemembers() {
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: WKWebView(), host: host)

        subject.cycleVideoDelay()
        XCTAssertEqual(session.videoDelayFrames, 2)
        subject.cycleVideoDelay()
        subject.cycleVideoDelay()
        subject.cycleVideoDelay()

        XCTAssertEqual(session.videoDelayFrames, 0)
        XCTAssertEqual(defaults.integer(forKey: XRSessionManager.videoDelayFramesKey), 0)
        XCTAssertEqual(subject.overlay?.statusMessage, String(format: XRStrings.videoDelay, 0))
    }

    func test_cycleVideoDelay_withoutSession_doesNothing() {
        subject.cycleVideoDelay()

        XCTAssertEqual(subject.videoDelayFrames, XRSessionManager.defaultVideoDelayFrames)
    }

    // MARK: - Browser events

    func test_webViewWillNavigate_activeWebView_endsWithoutNotifyingPage() {
        let webView = WKWebView()
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: webView, host: host)

        subject.webViewWillNavigate(webView)

        XCTAssertEqual(session.endCalls, [false])
    }

    func test_webViewWillNavigate_otherWebView_keepsSession() {
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: WKWebView(), host: host)

        subject.webViewWillNavigate(WKWebView())

        XCTAssertTrue(session.endCalls.isEmpty)
    }

    func test_selectedWebViewDidChange_otherTabInSameWindow_endsSession() {
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: WKWebView(), host: host)

        subject.selectedWebViewDidChange(to: WKWebView(), in: host)

        XCTAssertEqual(session.endCalls, [true])
    }

    func test_selectedWebViewDidChange_otherWindow_keepsSession() {
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: WKWebView(), host: host)

        subject.selectedWebViewDidChange(to: WKWebView(), in: MockXRSessionHost())

        XCTAssertTrue(session.endCalls.isEmpty)
    }

    func test_selectedWebViewDidChange_sameTab_keepsSession() {
        let webView = WKWebView()
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: webView, host: host)

        subject.selectedWebViewDidChange(to: webView, in: host)

        XCTAssertTrue(session.endCalls.isEmpty)
    }

    func test_overlayCloseButton_endsSessionNotifyingPage() {
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: WKWebView(), host: host)

        subject.overlay?.onClose?()

        XCTAssertEqual(session.endCalls, [true])
    }

    func test_overlayResize_forwardsViewportToSession() {
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: WKWebView(), host: host)

        subject.overlay?.onResize?(CGSize(width: 800, height: 400))

        XCTAssertEqual(session.viewportSizes, [CGSize(width: 800, height: 400)])
    }

    func test_appLifecycleNotifications_forwardToActiveSession() {
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: WKWebView(), host: host)

        notificationCenter.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        notificationCenter.post(name: UIApplication.willEnterForegroundNotification, object: nil)

        XCTAssertEqual(session.lifecycleEvents, ["background", "foreground"])
    }

    // MARK: - Helpers

    private func request(_ requested: XRAuthorization) -> XRSessionRequest {
        XRSessionRequest(origin: "https://example.com", requested: requested, useGeoAlignment: false)
    }

    private func makeWebViewInContainer() -> (WKWebView, UIView) {
        let container = UIView()
        let webView = WKWebView()
        container.addSubview(webView)
        return (webView, container)
    }
}

@MainActor
private final class MockXRSession: XRManagedSession {
    let cameraView = UIView()
    private weak var manager: XRSessionManager?
    private(set) var endCalls: [Bool] = []
    private(set) var viewportSizes: [CGSize] = []
    private(set) var lifecycleEvents: [String] = []
    var videoDelayFrames = 0

    init(manager: XRSessionManager) {
        self.manager = manager
    }

    func end(notifyPage: Bool) {
        endCalls.append(notifyPage)
        manager?.sessionDidEnd(self)
    }

    func appDidEnterBackground() {
        lifecycleEvents.append("background")
    }

    func appWillEnterForeground() {
        lifecycleEvents.append("foreground")
    }

    func viewportDidChange(to size: CGSize) {
        viewportSizes.append(size)
    }
}

@MainActor
private final class MockXRSessionHost: XRSessionHosting {
    private(set) var presentedAlerts: [UIAlertController] = []
    private(set) var presentedSessions: [XRSessionViewController] = []
    private(set) var sessionDidEndCount = 0

    func presentXRAlert(_ alert: UIAlertController) {
        presentedAlerts.append(alert)
    }

    func presentXRSession(_ viewController: XRSessionViewController) {
        presentedSessions.append(viewController)
    }

    func xrSessionDidEnd() {
        sessionDidEndCount += 1
    }
}

@MainActor
private final class MockXRPermissionPrompter: XRPermissionPrompting {
    var answer: XRAuthorization = .minimal
    private(set) var requests: [XRSessionRequest] = []

    func requestAuthorization(for request: XRSessionRequest, host: XRSessionHosting?) async -> XRAuthorization {
        requests.append(request)
        return answer
    }
}
