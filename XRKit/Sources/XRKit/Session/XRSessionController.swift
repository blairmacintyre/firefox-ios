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

    var anchors = XRAnchorStore()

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
    func start() {
        anchors.removeAll()
        configuration = Self.makeWorldTrackingConfiguration(sceneDepth: usesSceneDepth)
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
        usesSceneDepth = false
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
            configuration = Self.makeWorldTrackingConfiguration(sceneDepth: usesSceneDepth)
        } else if Self.supportsFrontCamera {
            configuration = ARFaceTrackingConfiguration()
        }
        run(options: [.resetTracking, .removeExistingAnchors])
    }

    func run(options: ARSession.RunOptions) {
        if options.contains(.removeExistingAnchors) {
            anchors.removeAll()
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
