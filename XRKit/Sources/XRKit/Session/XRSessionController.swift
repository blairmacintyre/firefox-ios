// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit

@MainActor
protocol XRSessionControllerDelegate: AnyObject {
    func sessionController(_ controller: XRSessionController, didChangeTrackingState state: ARCamera.TrackingState)
    func sessionControllerWasInterrupted(_ controller: XRSessionController)
    func sessionControllerInterruptionEnded(_ controller: XRSessionController)
    func sessionController(_ controller: XRSessionController, didFailWithError error: Error)
}

/// Owns the `ARSession` and everything ARKit knows about the world for the page that holds the session:
/// configuration, anchors, detection images and world maps. Delegate callbacks arrive on the main queue.
@MainActor
final class XRSessionController: NSObject {
    typealias Completion = @MainActor (_ success: Bool, _ error: String?) -> Void
    typealias PayloadCompletion = @MainActor (_ success: Bool, _ error: String?, _ payload: [String: Any]?) -> Void

    weak var delegate: XRSessionControllerDelegate?

    let session = ARSession()
    private(set) var configuration: ARConfiguration = XRSessionController.makeWorldTrackingConfiguration()
    private(set) var isRunning = false

    /// Send geometry as flat number arrays instead of `{x, y, z}` objects.
    var geometryArrays = false
    /// Whether the page may save and restore ARKit world maps. Off in private tabs.
    var allowsWorldMapAccess = false
    /// Whether ARKit should produce LiDAR depth, for pages using `depth-sensing`.
    var usesSceneDepth = false
    /// The v1 request flags (`light_intensity`, `camera`, `objects`) that select which frame data is sent.
    private(set) var requestOptions: [String: Any] = [:]

    var anchors = XRAnchorStore()
    var images = XRDetectionImageState()
    var pendingWorldMapRequest: PayloadCompletion?
    let cameraImageEncoder = XRCameraImageEncoder()

    var authorization: XRAuthorization = .notDetermined {
        didSet {
            guard authorization != oldValue else { return }
            authorizationDidChange()
        }
    }

    override init() {
        super.init()
        session.delegate = self
    }

    var usesFrontCamera: Bool {
        configuration is ARFaceTrackingConfiguration
    }

    static var supportsFrontCamera: Bool {
        ARFaceTrackingConfiguration.isSupported
    }

    // MARK: - Running

    /// Starts tracking from scratch for a new page session.
    func start(request: XRSessionRequest, options: [String: Any]) {
        requestOptions = options
        anchors.removeAll()
        images.removeAll()
        configuration = Self.makeWorldTrackingConfiguration(sceneDepth: usesSceneDepth)
        configuration.worldAlignment = request.useGeoAlignment ? .gravityAndHeading : .gravity
        run(options: [.resetTracking, .removeExistingAnchors])
    }

    func pause() {
        guard isRunning else { return }
        session.pause()
        isRunning = false
    }

    func resume() {
        guard !isRunning else { return }
        run(options: [])
    }

    func stop() {
        pause()
        anchors.removeAll()
        images.failAllPending(reason: "The XR session ended")
        images.removeAll()
        pendingWorldMapRequest?(false, "The XR session ended", nil)
        pendingWorldMapRequest = nil
        usesSceneDepth = false
        authorization = .notDetermined
    }

    /// Removes every anchor, including planes, and restarts tracking.
    func resetTracking() {
        anchors.removeAll()
        run(options: [.resetTracking, .removeExistingAnchors])
    }

    /// Switches between the world-facing and the user-facing (face tracking) camera.
    func switchCamera() {
        anchors.removeAll()
        if usesFrontCamera {
            let world = Self.makeWorldTrackingConfiguration(sceneDepth: usesSceneDepth)
            world.detectionImages = images.awaitingDetection
            world.worldAlignment = configuration.worldAlignment
            configuration = world
        } else if Self.supportsFrontCamera {
            configuration = ARFaceTrackingConfiguration()
        }
        run(options: [.resetTracking, .removeExistingAnchors])
    }

    func run(options: ARSession.RunOptions) {
        if options.contains(.removeExistingAnchors) {
            anchors.removeAllUserIDs()
        }
        session.run(configuration, options: options)
        isRunning = true
    }

    /// World tracking with plane detection, at the lowest camera resolution to keep per-frame costs down.
    static func makeWorldTrackingConfiguration(sceneDepth: Bool = false) -> ARWorldTrackingConfiguration {
        let configuration = ARWorldTrackingConfiguration()
        configuration.planeDetection = [.horizontal, .vertical]
        if sceneDepth, ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
            configuration.frameSemantics.insert(.smoothedSceneDepth)
        }
        let formats = ARWorldTrackingConfiguration.supportedVideoFormats
        if let smallest = formats.min(by: { $0.imageResolution.width < $1.imageResolution.width }) {
            configuration.videoFormat = smallest
        }
        return configuration
    }

    // MARK: - Authorization

    private func authorizationDidChange() {
        if let anchorsInFrame = session.currentFrame?.anchors {
            for anchor in anchorsInFrame {
                let id = XRAnchorPayload.pageID(for: anchor, store: anchors)
                guard !anchors.contains(id), shouldSend(anchor) else { continue }
                anchors.add(id: id, payload: XRAnchorPayload.make(for: anchor, id: id, geometryArrays: geometryArrays))
            }
        }
        if authorization.allowsWorldSensing {
            createPendingDetectionImages()
            if pendingWorldMapRequest != nil { fulfillWorldMapRequest() }
        } else if authorization != .notDetermined {
            images.failAllPending(reason: "The user denied access to world sensing data")
            pendingWorldMapRequest?(false, "The user denied access to world sensing data", nil)
            pendingWorldMapRequest = nil
        }
    }

    /// Anchors the page created are always shared; planes, faces and images need world-sensing permission.
    func shouldSend(_ anchor: ARAnchor) -> Bool {
        XRAnchorPayload.isAlwaysSent(anchor) || authorization.allowsWorldSensing
    }

    // MARK: - Page-created anchors

    /// Adds an anchor the page created. Fails if the ID is empty or already in use.
    func addAnchor(id: String, transform: simd_float4x4) -> Bool {
        let anchor = ARAnchor(name: id, transform: transform)
        guard anchors.mapUserID(id, toARKitID: anchor.identifier) else { return false }
        session.add(anchor: anchor)
        return true
    }

    /// Removes anchors by the IDs the page knows them by (its own IDs, or ARKit identifiers).
    func removeAnchors(ids: [String]) {
        guard let current = session.currentFrame?.anchors else { return }
        for id in ids {
            let arkitID = anchors.arkitID(forUserID: id) ?? UUID(uuidString: id)
            if let anchor = current.first(where: { $0.identifier == arkitID }) {
                session.remove(anchor: anchor)
            }
        }
    }
}

// MARK: - ARSessionDelegate

extension XRSessionController: @preconcurrency ARSessionDelegate {
    func session(_ session: ARSession, didAdd addedAnchors: [ARAnchor]) {
        for anchor in addedAnchors {
            if let image = anchor as? ARImageAnchor { imageAnchorDetected(image) }
            guard shouldSend(anchor) else { continue }
            let id = XRAnchorPayload.pageID(for: anchor, store: anchors)
            anchors.add(id: id, payload: XRAnchorPayload.make(for: anchor, id: id, geometryArrays: geometryArrays))
        }
    }

    func session(_ session: ARSession, didUpdate updatedAnchors: [ARAnchor]) {
        for anchor in updatedAnchors {
            let id = XRAnchorPayload.pageID(for: anchor, store: anchors)
            guard var payload = anchors.payloads[id] else { continue }
            XRAnchorPayload.update(&payload, for: anchor, geometryArrays: geometryArrays)
            anchors.update(id: id, payload: payload)
        }
    }

    func session(_ session: ARSession, didRemove removedAnchors: [ARAnchor]) {
        for anchor in removedAnchors {
            anchors.remove(id: XRAnchorPayload.pageID(for: anchor, store: anchors))
            anchors.unmapARKitID(anchor.identifier)
            if let image = anchor as? ARImageAnchor { imageAnchorRemoved(image) }
        }
    }

    func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        delegate?.sessionController(self, didChangeTrackingState: camera.trackingState)
    }

    func sessionWasInterrupted(_ session: ARSession) {
        delegate?.sessionControllerWasInterrupted(self)
    }

    func sessionInterruptionEnded(_ session: ARSession) {
        delegate?.sessionControllerInterruptionEnded(self)
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        isRunning = false
        delegate?.sessionController(self, didFailWithError: error)
    }

    func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool {
        true
    }
}
