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

/// Owns the `ARSession` for the page that holds the session: its configuration and the anchors the page created.
/// Delegate callbacks arrive on the main queue.
@MainActor
final class XRSessionController: NSObject {
    weak var delegate: XRSessionControllerDelegate?

    let session = ARSession()
    private(set) var configuration: ARConfiguration = XRSessionController.makeWorldTrackingConfiguration()
    private(set) var isRunning = false

    /// Whether ARKit should produce LiDAR depth, for pages using `depth-sensing`.
    var usesSceneDepth = false
    /// Whether the session tracks faces with the front (TrueDepth) camera instead of the world.
    var usesFaceTracking = false
    /// Images the page asked to track (`image-tracking`), detected in world tracking sessions.
    var detectionImages: Set<ARReferenceImage> = []

    var anchors = XRAnchorStore()
    /// ARKit anchors the page asked to keep in saved world maps (persistent anchors), by identifier.
    private(set) var persistentAnchorIDs: Set<UUID> = []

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

    /// The configuration a new page session starts with.
    func makeConfiguration() -> ARConfiguration {
        usesFaceTracking && Self.supportsFrontCamera
            ? Self.makeFaceTrackingConfiguration()
            : Self.makeWorldTrackingConfiguration(sceneDepth: usesSceneDepth, detectionImages: detectionImages)
    }

    // MARK: - Running

    /// Starts tracking from scratch for a new page session.
    func start() {
        anchors.removeAll()
        persistentAnchorIDs.removeAll()
        configuration = makeConfiguration()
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
        persistentAnchorIDs.removeAll()
        usesSceneDepth = false
        usesFaceTracking = false
        detectionImages = []
    }

    /// Removes every anchor, including planes, and restarts tracking without any loaded world map.
    func resetTracking() {
        anchors.removeAll()
        persistentAnchorIDs.removeAll()
        (configuration as? ARWorldTrackingConfiguration)?.initialWorldMap = nil
        run(options: [.resetTracking, .removeExistingAnchors])
    }

    /// Restarts tracking from a saved world map. ARKit relocalizes against it and restores its anchors, which keep
    /// their identifiers; the page's anchors from before are gone. Returns the persistent anchors in the map.
    func load(_ map: ARWorldMap) -> [UUID] {
        let configuration = Self.makeWorldTrackingConfiguration(sceneDepth: usesSceneDepth)
        configuration.initialWorldMap = map
        self.configuration = configuration
        anchors.removeAll()
        let restored = map.anchors.filter { !($0 is ARPlaneAnchor) && $0.name != nil }.map(\.identifier)
        persistentAnchorIDs = Set(restored)
        run(options: [.resetTracking, .removeExistingAnchors])
        return restored
    }

    /// Keeps the page's anchor `id` in saved world maps; returns its persistent handle.
    func persistAnchor(id: String) -> UUID? {
        guard let arkitID = anchors.arkitID(forUserID: id) else { return nil }
        persistentAnchorIDs.insert(arkitID)
        return arkitID
    }

    /// Tracks the persistent anchor `handle` as the page's anchor `id`.
    func restoreAnchor(handle: UUID, id: String) -> Bool {
        guard persistentAnchorIDs.contains(handle), anchors.userID(forARKitID: handle) == nil else { return false }
        return anchors.mapUserID(id, toARKitID: handle)
    }

    /// Stops reporting the page's anchor `id`. A persistent anchor stays in the session, so it is still saved in
    /// world maps; others are removed from ARKit.
    func deleteAnchor(id: String) {
        guard let arkitID = anchors.arkitID(forUserID: id) else { return }
        if persistentAnchorIDs.contains(arkitID) {
            anchors.unmapARKitID(arkitID)
        } else {
            removeAnchors(ids: [id])
        }
    }

    /// Removes a persistent anchor from the session, so later world maps no longer contain it.
    func deletePersistentAnchor(handle: UUID) {
        persistentAnchorIDs.remove(handle)
        anchors.unmapARKitID(handle)
        if let anchor = session.currentFrame?.anchors.first(where: { $0.identifier == handle }) {
            session.remove(anchor: anchor)
        }
    }

    func run(options: ARSession.RunOptions) {
        if options.contains(.removeExistingAnchors) {
            anchors.removeAll()
        }
        session.run(configuration, options: options)
        isRunning = true
    }

    /// World tracking with plane detection, at the lowest camera resolution to keep per-frame costs down.
    static func makeWorldTrackingConfiguration(
        sceneDepth: Bool = false,
        detectionImages: Set<ARReferenceImage> = []
    ) -> ARWorldTrackingConfiguration {
        let configuration = ARWorldTrackingConfiguration()
        configuration.planeDetection = [.horizontal, .vertical]
        if !detectionImages.isEmpty {
            configuration.detectionImages = detectionImages
            configuration.maximumNumberOfTrackedImages = min(detectionImages.count, XRImageTracking.maximumTrackedImages)
            configuration.automaticImageScaleEstimationEnabled = true
        }
        if sceneDepth, ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
            configuration.frameSemantics.insert(.smoothedSceneDepth)
        }
        let formats = ARWorldTrackingConfiguration.supportedVideoFormats
        if let smallest = formats.min(by: { $0.imageResolution.width < $1.imageResolution.width }) {
            configuration.videoFormat = smallest
        }
        return configuration
    }

    /// Front-camera face tracking of as many faces as the device can, with device motion where supported so the
    /// viewer and faces have world poses.
    static func makeFaceTrackingConfiguration() -> ARFaceTrackingConfiguration {
        let configuration = ARFaceTrackingConfiguration()
        configuration.maximumNumberOfTrackedFaces = ARFaceTrackingConfiguration.supportedNumberOfTrackedFaces
        configuration.isLightEstimationEnabled = true
        if ARFaceTrackingConfiguration.supportsWorldTracking {
            configuration.isWorldTrackingEnabled = true
        }
        return configuration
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
    func session(_ session: ARSession, didRemove removedAnchors: [ARAnchor]) {
        for anchor in removedAnchors {
            anchors.unmapARKitID(anchor.identifier)
            persistentAnchorIDs.remove(anchor.identifier)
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
