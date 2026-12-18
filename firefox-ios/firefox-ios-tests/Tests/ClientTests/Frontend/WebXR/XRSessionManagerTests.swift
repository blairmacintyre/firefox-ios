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
    private var clock: TestClock!

    override func setUp() {
        super.setUp()
        notificationCenter = NotificationCenter()
        clock = TestClock()
        prompter = MockXRPermissionPrompter()
        host = MockXRSessionHost()
        defaults = UserDefaults(suiteName: "XRSessionManagerTests")
        defaults.removePersistentDomain(forName: "XRSessionManagerTests")
        let clock = clock!
        subject = XRSessionManager(
            notificationCenter: notificationCenter,
            prompter: prompter,
            defaults: defaults,
            now: { clock.date }
        )
    }

    private func makeManager() -> XRSessionManager {
        let clock = clock!
        return XRSessionManager(
            notificationCenter: notificationCenter,
            prompter: prompter,
            defaults: defaults,
            now: { clock.date }
        )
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
        prompter.answer = XRPermissionAnswer(grant: XRSessionGrant(authorization: .worldSensing), remember: true)
        let session = MockXRSession(manager: subject)

        let granted = await subject.authorization(for: request(.worldSensing), from: session, isPrivate: false, host: host)

        XCTAssertEqual(granted.authorization, .worldSensing)
        XCTAssertEqual(prompter.requests.count, 1)
    }

    func test_authorization_repeatedRequest_usesRememberedAnswer() async {
        prompter.answer = XRPermissionAnswer(grant: XRSessionGrant(authorization: .minimal), remember: true)
        let session = MockXRSession(manager: subject)
        _ = await subject.authorization(for: request(.minimal), from: session, isPrivate: false, host: host)

        let granted = await subject.authorization(for: request(.minimal), from: session, isPrivate: false, host: host)

        XCTAssertEqual(granted.authorization, .minimal)
        XCTAssertEqual(prompter.requests.count, 1)
    }

    func test_authorization_notRemembered_asksAgain() async {
        prompter.answer = XRPermissionAnswer(grant: XRSessionGrant(authorization: .minimal), remember: false)
        let session = MockXRSession(manager: subject)
        _ = await subject.authorization(for: request(.minimal), from: session, isPrivate: false, host: host)

        _ = await subject.authorization(for: request(.minimal), from: session, isPrivate: false, host: host)

        XCTAssertEqual(prompter.requests.count, 2)
        XCTAssertTrue(subject.savedSites.isEmpty)
    }

    func test_authorization_rememberedInNormalTab_isSavedForLaterLaunches() async {
        prompter.answer = XRPermissionAnswer(grant: XRSessionGrant(authorization: .worldSensing), remember: true)
        let session = MockXRSession(manager: subject)
        _ = await subject.authorization(for: request(.worldSensing), from: session, isPrivate: false, host: host)

        let relaunched = makeManager()
        let granted = await relaunched.authorization(
            for: request(.worldSensing),
            from: MockXRSession(manager: relaunched),
            isPrivate: false,
            host: host
        )

        XCTAssertEqual(granted.authorization, .worldSensing)
        XCTAssertEqual(prompter.requests.count, 1)
        let expected = XRSavedSite(origin: "https://example.com", granted: XRSessionGrant(authorization: .worldSensing))
        XCTAssertEqual(relaunched.savedSites, [expected])
    }

    func test_authorization_rememberedInPrivateTab_isNotSaved() async {
        let session = MockXRSession(manager: subject)
        _ = await subject.authorization(for: request(.minimal), from: session, isPrivate: true, host: host)

        XCTAssertTrue(makeManager().savedSites.isEmpty)
        XCTAssertEqual(prompter.privateFlags, [true])
    }

    func test_forgetSite_asksAgain() async {
        let session = MockXRSession(manager: subject)
        _ = await subject.authorization(for: request(.minimal), from: session, isPrivate: false, host: host)

        subject.forgetSite("https://example.com")
        _ = await subject.authorization(for: request(.minimal), from: session, isPrivate: false, host: host)

        XCTAssertEqual(prompter.requests.count, 2)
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

        XCTAssertEqual(session.videoDelayFrames, XRSettings.defaultVideoDelayFrames)
    }

    func test_sessionDidStart_appliesVideoDelayFromSettings() {
        subject.settings.videoDelayFrames = 3
        let session = MockXRSession(manager: subject)

        subject.sessionDidStart(session, webView: WKWebView(), host: host)

        XCTAssertEqual(session.videoDelayFrames, 3)
    }

    // MARK: - Session menu

    func test_sessionMenuItems_withoutSession_isEmpty() {
        XCTAssertTrue(subject.sessionMenuItems().isEmpty)
    }

    func test_sessionMenuItems_offerResetSurfacesAndExit() {
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: WKWebView(), host: host)

        let titles = subject.sessionMenuItems().map(\.title)

        XCTAssertEqual(titles, [XRStrings.menuResetTracking, XRStrings.menuShowSurfaces, XRStrings.menuExit])
    }

    func test_sessionMenu_resetTracking_resetsAndShowsMessage() {
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: WKWebView(), host: host)

        subject.sessionMenuItems()[0].action()

        XCTAssertEqual(session.resetCount, 1)
        XCTAssertEqual(subject.overlay?.statusMessage, XRStrings.trackingReset)
    }

    func test_sessionMenu_surfaces_toggles() {
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: WKWebView(), host: host)

        subject.sessionMenuItems()[1].action()
        XCTAssertTrue(session.showsPlanes)
        XCTAssertEqual(subject.sessionMenuItems()[1].title, XRStrings.menuHideSurfaces)

        subject.sessionMenuItems()[1].action()
        XCTAssertFalse(session.showsPlanes)
    }

    func test_sessionMenu_exit_endsSessionNotifyingPage() {
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: WKWebView(), host: host)

        subject.sessionMenuItems()[2].action()

        XCTAssertEqual(session.endCalls, [true])
    }

    func test_edgeSwipe_opensMenuInOverlay() {
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: WKWebView(), host: host)

        subject.overlay?.onMenuRequest?()

        let menu = subject.overlay?.menu
        XCTAssertTrue(menu?.superview === subject.overlay)
        XCTAssertEqual(menu?.buttons.map { $0.configuration?.title }, subject.sessionMenuItems().map(\.title))
        XCTAssertTrue(session.endCalls.isEmpty)
    }

    func test_menu_secondRequestWhileShowing_keepsOneMenu() {
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: WKWebView(), host: host)
        subject.showSessionMenu()
        let first = subject.overlay?.menu

        subject.showSessionMenu()

        XCTAssertTrue(subject.overlay?.menu === first)
        XCTAssertEqual(subject.overlay?.subviews.filter { $0 is XRSessionMenuView }.count, 1)
    }

    func test_menu_backdropTap_closesWithoutAction() {
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: WKWebView(), host: host)
        subject.showSessionMenu()
        let menu = subject.overlay?.menu

        menu?.sendActions(for: .touchUpInside)

        XCTAssertNil(subject.overlay?.menu)
        XCTAssertNil(menu?.superview)
        XCTAssertTrue(session.endCalls.isEmpty)
        XCTAssertEqual(session.resetCount, 0)
    }

    func test_menu_choosingAction_closesAndRuns() {
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: WKWebView(), host: host)
        subject.showSessionMenu()

        subject.overlay?.menu?.buttons.first?.sendActions(for: .primaryActionTriggered)

        XCTAssertNil(subject.overlay?.menu)
        XCTAssertEqual(session.resetCount, 1)
    }

    // MARK: - Background

    func test_shortTimeInBackground_resumesSession() {
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: WKWebView(), host: host)

        notificationCenter.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        clock.date += XRSettings.backgroundTimeout - 1
        notificationCenter.post(name: UIApplication.willEnterForegroundNotification, object: nil)

        XCTAssertEqual(session.lifecycleEvents, ["background", "foreground"])
        XCTAssertTrue(session.endCalls.isEmpty)
    }

    func test_longTimeInBackground_endsSessionNotifyingPage() {
        let session = MockXRSession(manager: subject)
        subject.sessionDidStart(session, webView: WKWebView(), host: host)

        notificationCenter.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        clock.date += XRSettings.backgroundTimeout
        notificationCenter.post(name: UIApplication.willEnterForegroundNotification, object: nil)

        XCTAssertEqual(session.lifecycleEvents, ["background"])
        XCTAssertEqual(session.endCalls, [true])
        XCTAssertNil(subject.activeSession)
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

    func test_overlayOnClose_endsSessionNotifyingPage() {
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
        XRSessionRequest(origin: "https://example.com", requested: requested)
    }

    private func makeWebViewInContainer() -> (WKWebView, UIView) {
        let container = UIView()
        let webView = WKWebView()
        container.addSubview(webView)
        return (webView, container)
    }
}

private final class TestClock: @unchecked Sendable {
    var date = Date(timeIntervalSince1970: 1_000_000)
}

@MainActor
private final class MockXRSession: XRManagedSession {
    let cameraView = UIView()
    private weak var manager: XRSessionManager?
    private(set) var endCalls: [Bool] = []
    private(set) var viewportSizes: [CGSize] = []
    private(set) var lifecycleEvents: [String] = []
    private(set) var resetCount = 0
    var videoDelayFrames = 0
    var showsPlanes = false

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

    func resetTracking() {
        resetCount += 1
    }
}

@MainActor
private final class MockXRSessionHost: XRSessionHosting {
    private(set) var presentedPrompts: [UIViewController] = []
    private(set) var presentedSessions: [XRSessionViewController] = []
    private(set) var sessionDidEndCount = 0

    func presentXRPrompt(_ viewController: UIViewController) {
        presentedPrompts.append(viewController)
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
    var answer = XRPermissionAnswer(grant: XRSessionGrant(authorization: .minimal), remember: true)
    private(set) var requests: [XRSessionRequest] = []
    private(set) var privateFlags: [Bool] = []

    func requestAuthorization(
        for request: XRSessionRequest,
        isPrivate: Bool,
        host: XRSessionHosting?
    ) async -> XRPermissionAnswer {
        requests.append(request)
        privateFlags.append(isPrivate)
        return answer
    }
}
