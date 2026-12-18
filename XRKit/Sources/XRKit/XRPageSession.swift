// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit
import UIKit

/// The app side of an XR session: permission prompts, and showing or hiding the camera view and browser UI.
@MainActor
public protocol XRPageSessionDelegate: AnyObject {
    /// Asks the user how much the page may see. Called once per `requestSession`.
    func pageSession(_ session: XRPageSession, authorizationFor request: XRSessionRequest) async -> XRAuthorization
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
    public weak var delegate: XRPageSessionDelegate?
    public internal(set) var isActive = false
    /// The bridge protocol the page speaks: 1 until it posts a v2 message.
    var protocolVersion = 1
    /// v2 hit-test sources by the page's source ID, cast every frame.
    var hitTestSources: [Int: XRHitTestSource] = [:]
    /// The features the running v2 session enabled.
    var enabledFeatures: Set<String> = []
    var planeTracker = XRPlaneTracker()
    /// Whether the page is reading depth, so frames carry it.
    var sendsDepth = false
    lazy var cameraEncoder = XRCameraJPEGEncoder()
    public private(set) var showOptions: XRShowOptions = .browser

    /// The camera view to place behind the page's web view while the session is active.
    public var cameraView: UIView { renderer.view }

    let controller: XRSessionController
    let renderer: XRCameraRenderer
    private weak var evaluator: XRScriptEvaluator?
    private let originProvider: @MainActor () -> URL?
    private var dataCallback: String?
    private var cameraImageRequested = false
    private var sendingCameraImages = false
    private var nativeTimeSentCount = 0
    /// A random ID per session, given to the page instead of a device identifier.
    private let sessionID = UUID().uuidString

    /// - Parameters:
    ///   - evaluator: runs scripts in the page, normally the tab's web view.
    ///   - origin: the page's current URL, used for permission prompts.
    ///   - allowsWorldMapAccess: whether the page may save and restore world maps (false in private tabs).
    public init?(evaluator: XRScriptEvaluator,
                 origin: @escaping @MainActor () -> URL?,
                 allowsWorldMapAccess: Bool) {
        let controller = XRSessionController()
        guard let renderer = XRCameraRenderer(session: controller.session) else { return nil }
        self.controller = controller
        self.renderer = renderer
        self.evaluator = evaluator
        self.originProvider = origin
        controller.allowsWorldMapAccess = allowsWorldMapAccess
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
        dataCallback = nil
        cameraImageRequested = false
        sendingCameraImages = false
        if notifyPage {
            if protocolVersion == 2 {
                push(["type": "sessionEnded", "reason": "user"])
            } else {
                call(XRPageEvent.userStoppedAR.rawValue, argument: nil)
            }
        }
        delegate?.pageSessionDidEnd(self)
    }

    public func appDidEnterBackground() {
        guard isActive else { return }
        controller.pause()
        if protocolVersion == 2 {
            push(["type": "visibility", "state": "hidden"])
        } else {
            call(XRPageEvent.didMoveBackground.rawValue, argument: nil)
        }
    }

    public func appWillEnterForeground() {
        guard isActive else { return }
        controller.resume()
        if protocolVersion == 2 {
            push(["type": "visibility", "state": "visible"])
        } else {
            call(XRPageEvent.willEnterForeground.rawValue, argument: nil)
        }
    }

    /// The view changed size, for example on rotation.
    public func viewportDidChange(to size: CGSize) {
        guard isActive else { return }
        if protocolVersion == 2 {
            push(["type": "resize", "width": size.width, "height": size.height])
        } else {
            call(XRPageEvent.windowResize.rawValue, argument: ["width": size.width, "height": size.height])
        }
    }

    /// Display refreshes to hold each camera image after the page draws the matching frame (0 to 4).
    public var videoDelayFrames: Int {
        get { renderer.videoDelayFrames }
        set { renderer.videoDelayFrames = min(max(newValue, 0), XRFrameSync<ARFrame>.maxHeldFrames) }
    }

    public func setShowsDebugOverlay(_ shows: Bool) {
        renderer.showsPlanes = shows || showOptions.contains(.planes)
        call(XRPageEvent.showDebug.rawValue, argument: ["debug": shows])
    }

    public func resetTracking() {
        controller.resetTracking()
    }

    public func switchCamera() {
        controller.switchCamera()
    }

    public static var supportsCameraSwitching: Bool {
        XRSessionController.supportsFrontCamera
    }

    // MARK: - Messages from the page

    /// Handles a bridge message from the page's main frame. Unknown names are ignored.
    public func handleMessage(named name: String, body: Any) {
        if name == XRProtocolV2.handlerName {
            handleV2Message(body)
            return
        }
        guard let message = XRBridgeMessage(rawValue: name) else { return }
        let fields = body as? [String: Any] ?? [:]
        let callback = fields[XRKey.callback] as? String
        switch message {
        case .initAR:
            initialize(options: fields[XRKey.options] as? [String: Any] ?? [:], callback: callback)
        case .requestSession, .watchAR:
            requestSession(fields: fields, callback: message == .requestSession ? callback : nil)
        case .stopAR:
            end(notifyPage: false)
            if let callback { call(callback, argument: nil) }
        case .onUpdate:
            renderer.pageDidRenderFrame(pageTimestamp: (fields[XRKey.timestamp] as? NSNumber)?.intValue)
        case .setUIOptions:
            updateShowOptions(XRShowOptions(uiOptions: fields))
        case .removeAnchors:
            controller.removeAnchors(ids: (body as? [Any] ?? []).compactMap { $0 as? String })
        case .setNumberOfTrackedImages:
            controller.setNumberOfTrackedImages((fields[XRKey.numberOfTrackedImages] as? NSNumber)?.intValue ?? 0)
        case .requestComputerVisionData:
            cameraImageRequested = true
        case .startSendingComputerVisionData:
            sendingCameraImages = true
        case .stopSendingComputerVisionData:
            sendingCameraImages = false
        default:
            handleWorldMessage(message, fields: fields, callback: callback)
        }
    }

    /// Messages that query or change what ARKit tracks; all of them answer through a callback.
    private func handleWorldMessage(_ message: XRBridgeMessage, fields: [String: Any], callback: String?) {
        guard let callback else { return }
        let respond: @MainActor ([String: Any]) -> Void = { [weak self] in self?.call(callback, argument: $0) }
        let name = fields[XRKey.uid] as? String ?? ""
        switch message {
        case .hitTest:
            call(callback, argument: hitTest(fields))
        case .addAnchor:
            respond(addAnchor(fields))
        case .createImageAnchor:
            controller.createDetectionImage(fields) { respond(Self.result("created", $0, $1)) }
        case .activateDetectionImage:
            controller.activateDetectionImage(name) { ok, error, anchor in
                var result = Self.result("activated", ok, error)
                result["imageAnchor"] = anchor
                respond(result)
            }
        case .deactivateDetectionImage:
            controller.deactivateDetectionImage(name) { respond(Self.result("deactivated", $0, $1)) }
        case .destroyImageAnchor, .destroyDetectionImage:
            controller.destroyDetectionImage(name) { respond(Self.result("destroyed", $0, $1)) }
        case .getWorldMap:
            controller.getWorldMap { ok, error, map in
                var result = Self.result("saved", ok, error)
                result["worldMap"] = map
                respond(result)
            }
        case .setWorldMap:
            controller.setWorldMap(fields[XRKey.worldMap] as? String ?? "") { respond(Self.result("loaded", $0, $1)) }
        default:
            break
        }
    }

    private static func result(_ key: String, _ success: Bool, _ error: String?) -> [String: Any] {
        var result: [String: Any] = [key: success]
        if let error { result["error"] = error }
        return result
    }

    // MARK: - Session setup

    private func initialize(options: [String: Any], callback: String?) {
        controller.geometryArrays = (options[XRKey.geometryArrays] as? Bool) ?? false
        updateShowOptions(XRShowOptions(uiOptions: options[XRKey.ui] as? [String: Any]))
        nativeTimeSentCount = 0
        guard let callback else { return }
        let screen = cameraView.window?.screen ?? UIScreen.main
        call(callback, argument: [
            "deviceUUID": sessionID,
            "isIpad": UIDevice.current.userInterfaceIdiom == .pad,
            "systemVersion": UIDevice.current.systemVersion,
            "screenScale": screen.nativeScale,
            "screenSize": NSCoder.string(for: screen.nativeBounds.size)
        ])
    }

    private func requestSession(fields: [String: Any], callback: String?) {
        guard let dataCallback = fields[XRKey.dataCallback] as? String ?? fields[XRKey.callback] as? String,
              XRScriptCall.isValidFunctionName(dataCallback)
        else {
            if let callback { call(callback, argument: ["error": "not data_callback parameter"]) }
            return
        }
        let options = fields[XRKey.options] as? [String: Any] ?? [:]
        guard let url = originProvider(), let origin = Self.origin(of: url) else {
            if let callback { call(callback, argument: ["error": "no web page loaded"]) }
            return
        }
        let request = XRSessionRequest(origin: origin, options: options)
        Task { [weak self] in
            guard let self, let delegate else { return }
            let granted = await delegate.pageSession(self, authorizationFor: request)
            self.begin(request: request, options: options, granted: granted, dataCallback: dataCallback, callback: callback)
        }
    }

    private func begin(
        request: XRSessionRequest,
        options: [String: Any],
        granted: XRAuthorization,
        dataCallback: String,
        callback: String?
    ) {
        let wasActive = isActive
        controller.authorization = granted
        if granted.allowsSession {
            self.dataCallback = dataCallback
            cameraImageRequested = (options[XRKey.computerVisionData] as? Bool) ?? false
            sendingCameraImages = cameraImageRequested
            if !wasActive {
                startSession(request: request, granted: granted, options: options)
            }
        } else if wasActive {
            end(notifyPage: false)
        }
        call(XRPageEvent.userGrantedComputerVisionData.rawValue, argument: ["granted": granted.allowsCameraImage])
        call(XRPageEvent.userGrantedWorldSensingData.rawValue, argument: ["granted": granted.allowsWorldSensing])
        if let callback {
            call(callback, argument: [
                "cameraAccess": granted.allowsCameraImage,
                "worldAccess": granted.allowsWorldSensing,
                "webXRAccess": granted.allowsSession
            ])
        }
    }

    /// `scheme://host[:port]`, what permission prompts show and what grants are keyed by.
    static func origin(of url: URL) -> String? {
        guard let scheme = url.scheme, let host = url.host() else { return nil }
        return url.port.map { "\(scheme)://\(host):\($0)" } ?? "\(scheme)://\(host)"
    }

    private func updateShowOptions(_ options: XRShowOptions) {
        showOptions = options
        renderer.showsPlanes = options.contains(.planes)
    }

    // MARK: - World queries

    private func hitTest(_ fields: [String: Any]) -> [[String: Any]] {
        guard isActive, let frame = controller.session.currentFrame else { return [] }
        let point = CGPoint(x: (fields[XRKey.x] as? NSNumber)?.doubleValue ?? 0.5,
                            y: (fields[XRKey.y] as? NSNumber)?.doubleValue ?? 0.5)
        let types = (fields[XRKey.type] as? NSNumber)?.intValue ?? XRHitTestTarget.existingPlaneUsingGeometry
        return controller.hitTest(normalizedViewPoint: point, types: types, frame: frame, viewport: renderer.viewport)
    }

    private func addAnchor(_ fields: [String: Any]) -> [String: Any] {
        guard let id = fields[XRKey.uuid] as? String,
              let transform = simd_float4x4(jsonValue: fields[XRKey.transform]),
              controller.addAnchor(id: id, transform: transform)
        else { return [:] }
        return [XRKey.uuid: id, XRKey.transform: fields[XRKey.transform] ?? []]
    }

    // MARK: - Frames

    private func send(_ frame: ARFrame, viewport: XRViewport) {
        guard isActive else { return }
        if protocolVersion == 2 {
            push(v2FrameMessage(for: frame, viewport: viewport))
            return
        }
        guard let dataCallback else { return }
        if nativeTimeSentCount < 2 {
            nativeTimeSentCount += 1
            call(XRPageEvent.nativeTime.rawValue, argument: ["nativeTime": frame.timestamp * 1000])
        }
        call(dataCallback, argument: controller.frameData(for: frame, viewport: viewport))
        guard cameraImageRequested, sendingCameraImages else { return }
        if let image = controller.cameraImageData(for: frame, viewport: viewport) {
            cameraImageRequested = false
            call(XRPageEvent.computerVisionData.rawValue, argument: image)
        }
    }

    func call(_ function: String, argument: Any?) {
        guard let script = XRScriptCall.script(function: function, argument: argument) else { return }
        evaluateScript(script)
    }

    func evaluateScript(_ script: String) {
        evaluator?.evaluateXRScript(script)
    }

    func currentURL() -> URL? {
        originProvider()
    }

    /// Starts ARKit for a granted request and tells the app to show the session.
    func startSession(request: XRSessionRequest, granted: XRAuthorization, options: [String: Any] = [:]) {
        controller.authorization = granted
        renderer.reset()
        controller.start(request: request, options: options)
        isActive = true
        delegate?.pageSessionDidStart(self)
    }
}

// MARK: - XRSessionControllerDelegate

extension XRPageSession: XRSessionControllerDelegate {
    func sessionController(_ controller: XRSessionController, didChangeTrackingState state: ARCamera.TrackingState) {
        let status = XRTrackingStatus(state)
        call(XRPageEvent.trackingChanged.rawValue, argument: status.pageValue)
        delegate?.pageSession(self, didUpdateStatusMessage: status.userMessage)
    }

    func sessionControllerWasInterrupted(_ controller: XRSessionController) {
        if protocolVersion == 2 {
            push(["type": "visibility", "state": "hidden"])
        } else {
            call(XRPageEvent.interrupted.rawValue, argument: nil)
        }
    }

    func sessionControllerInterruptionEnded(_ controller: XRSessionController) {
        if protocolVersion == 2 {
            push(["type": "visibility", "state": "visible"])
        } else {
            call(XRPageEvent.interruptionEnded.rawValue, argument: nil)
        }
    }

    func sessionController(_ controller: XRSessionController, didFailWithError error: Error) {
        let nsError = error as NSError
        call(XRPageEvent.error.rawValue, argument: [
            "domain": nsError.domain, "code": nsError.code, "message": nsError.localizedDescription
        ])
        delegate?.pageSession(self, didUpdateStatusMessage: nsError.localizedDescription)
    }
}
