// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit
import UIKit

/// The app side of an XR session: permission prompts, and showing or hiding the camera view and browser UI.
@MainActor
public protocol XRPageSessionDelegate: AnyObject {
    /// Asks the user how much the page may see. Called once per `requestSession`.
    func pageSession(_ session: XRPageSession, authorizationFor request: XRSessionRequest) async -> XRSessionGrant
    /// The session is running: put `cameraView` behind the page, make the web view transparent, hide toolbars.
    func pageSessionDidStart(_ session: XRPageSession)
    /// The session ended: undo everything done in `pageSessionDidStart`.
    func pageSessionDidEnd(_ session: XRPageSession)
    /// ARKit reported a problem the user should see, such as limited tracking. Nil clears it.
    func pageSession(_ session: XRPageSession, didUpdateStatusMessage message: String?)
}

/// One page's XR session: handles the page's bridge messages, runs ARKit, and streams frames back.
///
/// Create it lazily when a page first sends a bridge message. Only one may be running at a time across the
/// app, because ARKit allows one camera session per process; the app ends the old one before starting another.
@MainActor
public final class XRPageSession {
    /// The message handler the page posts every bridge message to.
    public static let messageHandlerName = XRProtocolV2.handlerName

    public weak var delegate: XRPageSessionDelegate?
    public internal(set) var isActive = false
    /// Hit-test sources by the page's source ID, cast every frame.
    var hitTestSources: [Int: XRHitTestSource] = [:]
    /// The features the running session enabled.
    var enabledFeatures: Set<String> = []
    var planeTracker = XRPlaneTracker()
    /// Whether the page is reading depth, so frames carry it.
    var sendsDepth = false
    lazy var cameraEncoder = XRCameraJPEGEncoder()
    var faceEncoder = XRFaceEncoder()

    /// The camera view to place behind the page's web view while the session is active.
    public var cameraView: UIView { renderer.view }

    let controller: XRSessionController
    let renderer: XRCameraRenderer
    private weak var evaluator: XRScriptEvaluator?
    private let originProvider: @MainActor () -> URL?

    /// - Parameters:
    ///   - evaluator: runs scripts in the page, normally the tab's web view.
    ///   - origin: the page's current URL, used for permission prompts.
    public init?(evaluator: XRScriptEvaluator, origin: @escaping @MainActor () -> URL?) {
        let controller = XRSessionController()
        guard let renderer = XRCameraRenderer(session: controller.session) else { return nil }
        self.controller = controller
        self.renderer = renderer
        self.evaluator = evaluator
        self.originProvider = origin
        controller.delegate = self
        renderer.onNewFrame = { [weak self] frame, viewport in self?.send(frame, viewport: viewport) }
    }

    /// Whether this device can run WebXR AR sessions at all.
    public static var isSupported: Bool {
        ARWorldTrackingConfiguration.isSupported
    }

    // MARK: - Lifecycle driven by the app

    /// Ends the session. `notifyPage` tells the page the user stopped it; leave it off when the page is going away.
    public func end(notifyPage: Bool) {
        guard isActive else { return }
        isActive = false
        hitTestSources.removeAll()
        enabledFeatures.removeAll()
        planeTracker.reset()
        sendsDepth = false
        controller.stop()
        renderer.reset()
        if notifyPage { push(["type": "sessionEnded", "reason": "user"]) }
        delegate?.pageSessionDidEnd(self)
    }

    public func appDidEnterBackground() {
        guard isActive else { return }
        controller.pause()
        push(["type": "visibility", "state": "hidden"])
    }

    public func appWillEnterForeground() {
        guard isActive else { return }
        controller.resume()
        push(["type": "visibility", "state": "visible"])
    }

    /// The view changed size, for example on rotation.
    public func viewportDidChange(to size: CGSize) {
        guard isActive else { return }
        push(["type": "resize", "width": size.width, "height": size.height])
    }

    /// Display refreshes to hold each camera image after the page draws the matching frame (0 to 4).
    public var videoDelayFrames: Int {
        get { renderer.videoDelayFrames }
        set { renderer.videoDelayFrames = min(max(newValue, 0), XRFrameSync<ARFrame>.maxHeldFrames) }
    }

    public func resetTracking() {
        controller.resetTracking()
    }

    /// Draws the outlines of the planes ARKit has detected over the camera image, for debugging.
    public var showsPlanes: Bool {
        get { renderer.showsPlanes }
        set { renderer.showsPlanes = newValue }
    }

    // MARK: - Messages from the page

    /// Handles a bridge message from the page's main frame. Messages to other handlers are ignored.
    public func handleMessage(named name: String, body: Any) {
        guard name == Self.messageHandlerName else { return }
        handleV2Message(body)
    }

    /// `scheme://host[:port]`, what permission prompts show and what grants are keyed by.
    static func origin(of url: URL) -> String? {
        guard let scheme = url.scheme, let host = url.host() else { return nil }
        return url.port.map { "\(scheme)://\(host):\($0)" } ?? "\(scheme)://\(host)"
    }

    // MARK: - Frames

    private func send(_ frame: ARFrame, viewport: XRViewport) {
        guard isActive else { return }
        push(v2FrameMessage(for: frame, viewport: viewport))
    }

    func evaluateScript(_ script: String) {
        evaluator?.evaluateXRScript(script)
    }

    func currentURL() -> URL? {
        originProvider()
    }

    /// Starts ARKit for a granted request and tells the app to show the session.
    func startSession() {
        renderer.reset()
        controller.start()
        isActive = true
        delegate?.pageSessionDidStart(self)
    }
}

// MARK: - XRSessionControllerDelegate

extension XRPageSession: XRSessionControllerDelegate {
    func sessionController(_ controller: XRSessionController, didChangeTrackingState state: ARCamera.TrackingState) {
        delegate?.pageSession(self, didUpdateStatusMessage: XRTrackingStatus(state).userMessage)
    }

    func sessionControllerWasInterrupted(_ controller: XRSessionController) {
        push(["type": "visibility", "state": "hidden"])
    }

    func sessionControllerInterruptionEnded(_ controller: XRSessionController) {
        push(["type": "visibility", "state": "visible"])
    }

    func sessionController(_ controller: XRSessionController, didFailWithError error: Error) {
        delegate?.pageSession(self, didUpdateStatusMessage: (error as NSError).localizedDescription)
    }
}
