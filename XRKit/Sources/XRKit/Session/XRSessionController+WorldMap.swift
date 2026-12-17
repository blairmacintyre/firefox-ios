// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit

extension XRSessionController {
    /// Captures the current world map for the page. Waits for the permission answer if it hasn't come yet.
    func getWorldMap(completion: @escaping PayloadCompletion) {
        pendingWorldMapRequest?(false, "World Map request cancelled by subsequent call to get World Map.", nil)
        pendingWorldMapRequest = nil
        guard allowsWorldMapAccess else {
            completion(false, "World maps are not available in this tab", nil)
            return
        }
        switch authorization {
        case .worldSensing, .videoCameraAccess:
            pendingWorldMapRequest = completion
            fulfillWorldMapRequest()
        case .notDetermined:
            pendingWorldMapRequest = completion
        case .minimal, .denied:
            completion(false, "The user denied access to world sensing data", nil)
        }
    }

    func fulfillWorldMapRequest() {
        guard let completion = pendingWorldMapRequest else { return }
        pendingWorldMapRequest = nil
        if let reason = worldMapUnavailableReason {
            completion(false, reason, nil)
            return
        }
        session.getCurrentWorldMap { map, error in
            let summary = map.flatMap(XRWorldMapCoding.Summary.init(map:))
            let failure = map == nil ? "Request to get World Map failed: \(error?.localizedDescription ?? "unknown")"
                                     : "Request to get World Map failed: couldn't compress data"
            Task { @MainActor in
                guard let summary else {
                    completion(false, failure, nil)
                    return
                }
                completion(true, nil, summary.responsePayload)
            }
        }
    }

    /// Restarts tracking from a world map the page saved earlier, restoring the anchors it contains.
    func setWorldMap(_ encoded: String, completion: Completion) {
        guard allowsWorldMapAccess else {
            completion(false, "World maps are not available in this tab")
            return
        }
        guard authorization.allowsWorldSensing else {
            completion(false, "The user denied access to world sensing data, so cannot set map")
            return
        }
        guard let world = configuration as? ARWorldTrackingConfiguration else {
            completion(false, "Cannot load World Map when using user-facing camera")
            return
        }
        guard let map = XRWorldMapCoding.decode(encoded) else {
            completion(false, "The World Map may be invalid, it couldn't be decoded.")
            return
        }
        world.initialWorldMap = map
        run(options: [.resetTracking, .removeExistingAnchors])
        world.initialWorldMap = nil
        for anchor in map.anchors {
            if let name = anchor.name { anchors.mapUserID(name, toARKitID: anchor.identifier) }
        }
        completion(true, nil)
    }

    private var worldMapUnavailableReason: String? {
        guard !usesFrontCamera else { return "Cannot get World Map when using the front facing camera" }
        guard let frame = session.currentFrame, case .normal = frame.camera.trackingState else {
            return "Cannot get World Map until tracking is fully initialized"
        }
        guard frame.worldMappingStatus != .notAvailable else {
            return "Cannot get World Map until World Mapping has started"
        }
        return nil
    }
}
