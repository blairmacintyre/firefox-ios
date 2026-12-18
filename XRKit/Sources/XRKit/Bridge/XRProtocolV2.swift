// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit
import UIKit

/// Bridge protocol v2, spoken by the 2026 `webxr-ios-js` (see its `docs/DESIGN.md`). The page posts
/// `{v: 2, type, id?, ...}` to one message handler; native answers and pushes through `__webxrIOS.receive`.
enum XRProtocolV2 {
    static let handlerName = "webxr"
    /// The custom feature for saving and restoring ARKit world maps (`getWorldMap`, `loadWorldMap` and persistent
    /// anchors).
    static let worldMapFeature = "webxr-ios-world-map"
    /// The custom feature for tracking faces with the front camera.
    static let faceTrackingFeature = "webxr-ios-face-tracking"
    static let imageTrackingFeature = "image-tracking"
    /// Features that need world tracking, so they are unavailable in face tracking sessions.
    static let worldTrackingFeatures: Set<String> = [
        "hit-test", "anchors", "plane-detection", "depth-sensing", worldMapFeature, imageTrackingFeature
    ]

    /// Session features this device can enable; depth needs LiDAR.
    static let supportedFeatures: Set<String> = {
        var features: Set<String> = [
            "viewer", "local", "local-floor", "unbounded", "dom-overlay", "hit-test", "anchors",
            "plane-detection", "light-estimation", "camera-access", worldMapFeature, imageTrackingFeature
        ]
        if supportsDepth { features.insert("depth-sensing") }
        if ARFaceTrackingConfiguration.isSupported { features.insert(faceTrackingFeature) }
        return features
    }()
    /// Features that reveal the user's surroundings, so they need world-sensing permission.
    static let worldSensingFeatures: Set<String> = [
        "hit-test", "anchors", "plane-detection", "light-estimation", "depth-sensing", worldMapFeature,
        faceTrackingFeature, imageTrackingFeature
    ]
    /// Features that hand the page the camera image, so they need camera-access permission.
    static let cameraFeatures: Set<String> = ["camera-access"]

    static var supportsDepth: Bool {
        ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth)
    }

    /// The script that hands `message` to the page.
    static func receiveScript(_ message: [String: Any]) -> String? {
        guard let json = XRScriptCall.encode(message) else { return nil }
        return "window.__webxrIOS&&window.__webxrIOS.receive(\(json))"
    }

    /// The features a session gets: all required ones (already checked as supported and allowed) and the supported
    /// optional ones the permission allows.
    static func enabledFeatures(required: [String], optional: [String], grant: XRSessionGrant) -> [String] {
        var seen = Set<String>()
        var allowedOptional = optional.filter { supportedFeatures.contains($0) && allows(grant, $0) }
        if (required + allowedOptional).contains(faceTrackingFeature) {
            allowedOptional.removeAll(where: worldTrackingFeatures.contains)
        }
        return (required + allowedOptional).filter { seen.insert($0).inserted }
    }

    /// A required feature that cannot run alongside the others: face tracking uses the front camera, so features
    /// that need world tracking cannot be required with it.
    static func conflictingFeature(in required: [String]) -> String? {
        guard required.contains(faceTrackingFeature) else { return nil }
        return required.first(where: worldTrackingFeatures.contains)
    }

    static func allows(_ grant: XRSessionGrant, _ feature: String) -> Bool {
        if feature == worldMapFeature { return grant.worldMap }
        if cameraFeatures.contains(feature) { return grant.authorization.allowsCameraImage }
        return grant.authorization.allowsWorldSensing || !worldSensingFeatures.contains(feature)
    }

    /// The permission level to ask for.
    static func requestedAuthorization(required: [String], optional: [String]) -> XRAuthorization {
        let features = required + optional
        if features.contains(where: cameraFeatures.contains) { return .videoCameraAccess }
        return features.contains(where: worldSensingFeatures.contains) ? .worldSensing : .minimal
    }

    static func unsupportedFeature(in required: [String]) -> String? {
        required.first { !supportedFeatures.contains($0) }
    }

    static func trackingName(_ status: XRTrackingStatus) -> String {
        switch status {
        case .normal: return "normal"
        case .notAvailable: return "notAvailable"
        case .relocalizing: return "relocalizing"
        case .initializing, .excessiveMotion, .insufficientFeatures: return "limited"
        }
    }

    /// The floor's height in world coordinates: a plane ARKit classified as floor, or else the lowest large
    /// horizontal plane well below the camera. Nil until one is found.
    static func floorHeight(in frame: ARFrame) -> Float? {
        let cameraY = frame.camera.transform.columns.3.y
        let planes = frame.anchors.compactMap { $0 as? ARPlaneAnchor }.filter {
            $0.alignment == .horizontal && $0.transform.columns.3.y < cameraY - 0.5
        }
        if ARPlaneAnchor.isClassificationSupported,
           let floor = planes.filter({ $0.classification == .floor }).map(\.transform.columns.3.y).min() {
            return floor
        }
        return planes
            .filter { $0.planeExtent.width * $0.planeExtent.height >= 1 }
            .map(\.transform.columns.3.y)
            .min()
    }
}

extension XRPageSession {
    func handleV2Message(_ body: Any) {
        guard let fields = body as? [String: Any], let type = fields["type"] as? String else { return }
        let id = (fields["id"] as? NSNumber)?.intValue
        switch type {
        case "hello":
            reply(id, result: helloResult())
        case "requestSession":
            requestSessionV2(fields, id: id)
        case "endSession":
            end(notifyPage: false)
        case "frameDone":
            renderer.pageDidRenderFrame(pageTimestamp: (fields["timestamp"] as? NSNumber)?.intValue)
        case "hitTestSource", "updateHitTestSource":
            guard let sourceID = (fields["sourceId"] as? NSNumber)?.intValue,
                  let source = XRHitTestSource(fields: fields) else { return }
            hitTestSources[sourceID] = source
        case "cancelHitTestSource":
            if let sourceID = (fields["sourceId"] as? NSNumber)?.intValue { hitTestSources[sourceID] = nil }
        case "createAnchor":
            createAnchorV2(fields, id: id)
        case "deleteAnchor":
            if let anchorID = fields["anchorId"] as? String { controller.deleteAnchor(id: anchorID) }
        case "getWorldMap", "loadWorldMap", "persistAnchor", "restoreAnchor", "deletePersistentAnchor":
            handleWorldMapMessage(type, fields: fields, id: id)
        case "setFeatureOptions":
            if let depth = fields["depth"] as? Bool { sendsDepth = depth }
        default:
            replyError(id, name: "NotSupportedError", message: "Unknown message \"\(type)\"")
        }
    }

    func push(_ message: [String: Any]) {
        guard let script = XRProtocolV2.receiveScript(message) else { return }
        evaluateScript(script)
    }

    func reply(_ id: Int?, result: [String: Any]) {
        guard let id else { return }
        push(["type": "reply", "id": id, "ok": true, "result": result])
    }

    func replyError(_ id: Int?, name: String, message: String) {
        guard let id else { return }
        push(["type": "reply", "id": id, "ok": false, "error": ["name": name, "message": message]])
    }

    private func helloResult() -> [String: Any] {
        let screen = cameraView.window?.screen ?? UIScreen.main
        return [
            "version": 2,
            "features": XRProtocolV2.supportedFeatures.sorted(),
            "device": [
                "screen": ["width": screen.bounds.width, "height": screen.bounds.height, "scale": screen.nativeScale],
                "lidar": XRProtocolV2.supportsDepth,
                "frontCamera": XRSessionController.supportsFrontCamera
            ]
        ]
    }

    private func requestSessionV2(_ fields: [String: Any], id: Int?) {
        let required = (fields["requiredFeatures"] as? [Any] ?? []).compactMap { $0 as? String }
        let optional = (fields["optionalFeatures"] as? [Any] ?? []).compactMap { $0 as? String }
        guard fields["mode"] as? String == "immersive-ar" else {
            return replyError(id, name: "NotSupportedError", message: "Only immersive-ar sessions are supported")
        }
        if let missing = XRProtocolV2.unsupportedFeature(in: required) {
            return replyError(id, name: "NotSupportedError", message: "Feature \"\(missing)\" is not supported")
        }
        if let conflict = XRProtocolV2.conflictingFeature(in: required) {
            return replyError(
                id,
                name: "NotSupportedError",
                message: "Feature \"\(conflict)\" cannot be used with \(XRProtocolV2.faceTrackingFeature)"
            )
        }
        guard !isActive else {
            return replyError(id, name: "InvalidStateError", message: "A session is already running")
        }
        guard let url = currentURL(), let origin = Self.origin(of: url) else {
            return replyError(id, name: "SecurityError", message: "No web page is loaded")
        }
        let requested = XRProtocolV2.requestedAuthorization(required: required, optional: optional)
        let wantsWorldMap = (required + optional).contains(XRProtocolV2.worldMapFeature)
        let request = XRSessionRequest(origin: origin, requested: requested, wantsWorldMap: wantsWorldMap)
        Task { [weak self] in
            guard let self, let delegate = self.delegate else { return }
            let granted = await delegate.pageSession(self, authorizationFor: request)
            guard granted.authorization.allowsSession,
                  required.allSatisfy({ XRProtocolV2.allows(granted, $0) }) else {
                return self.replyError(id, name: "NotAllowedError", message: "The user did not allow the session")
            }
            guard !self.isActive else {
                return self.replyError(id, name: "InvalidStateError", message: "A session is already running")
            }
            let enabled = XRProtocolV2.enabledFeatures(required: required, optional: optional, grant: granted)
            self.enabledFeatures = Set(enabled)
            self.controller.usesSceneDepth = enabled.contains("depth-sensing")
            self.controller.usesFaceTracking = enabled.contains(XRProtocolV2.faceTrackingFeature)
            var result: [String: Any] = ["enabledFeatures": enabled]
            self.controller.detectionImages = []
            if enabled.contains(XRProtocolV2.imageTrackingFeature) {
                let images = XRImageTracking.referenceImages(from: fields["trackedImages"])
                let scores = await XRImageTracking.scores(for: images)
                self.controller.detectionImages = XRImageTracking.detectionImages(images, scores: scores)
                result["trackedImageScores"] = scores
            }
            guard !self.isActive else {
                return self.replyError(id, name: "InvalidStateError", message: "A session is already running")
            }
            self.faceEncoder = XRFaceEncoder()
            self.startSession()
            self.reply(id, result: result)
        }
    }

    private func createAnchorV2(_ fields: [String: Any], id: Int?) {
        guard isActive else { return replyError(id, name: "InvalidStateError", message: "No session is running") }
        guard let transform = simd_float4x4(jsonValue: fields["transform"]) else {
            return replyError(id, name: "TypeError", message: "The anchor needs a transform")
        }
        let anchorID = UUID().uuidString
        guard controller.addAnchor(id: anchorID, transform: transform) else {
            return replyError(id, name: "OperationError", message: "The anchor could not be created")
        }
        reply(id, result: ["anchorId": anchorID])
    }

    func v2FrameMessage(for frame: ARFrame, viewport: XRViewport) -> [String: Any] {
        let viewer = frame.camera.viewMatrix(for: viewport.orientation).inverse
        var message: [String: Any] = [
            "type": "frame",
            "timestamp": XRFrameSync<ARFrame>.pageTimestamp(frame.timestamp),
            "viewer": viewer.columnMajorArray,
            "projection": controller.projectionMatrix(for: frame, viewport: viewport).columnMajorArray,
            "viewport": ["width": viewport.size.width, "height": viewport.size.height],
            "tracking": XRProtocolV2.trackingName(XRTrackingStatus(frame.camera.trackingState))
        ]
        if let floor = XRProtocolV2.floorHeight(in: frame) { message["floor"] = floor }
        if !hitTestSources.isEmpty {
            message["hitTests"] = Dictionary(uniqueKeysWithValues: hitTestSources.map { sourceID, source in
                (String(sourceID), source.cast(in: controller.session, viewer: viewer).map(\.columnMajorArray))
            })
        }
        let pageAnchors = frame.anchors.compactMap { anchor -> [String: Any]? in
            guard !(anchor is ARPlaneAnchor),
                  let id = controller.anchors.userID(forARKitID: anchor.identifier) else { return nil }
            return ["id": id, "transform": anchor.transform.columnMajorArray]
        }
        if !pageAnchors.isEmpty { message["anchors"] = pageAnchors }
        if enabledFeatures.contains("plane-detection"),
           let changes = planeTracker.changes(for: XRPlaneTracker.planes(in: frame)) {
            message["planes"] = changes
        }
        if enabledFeatures.contains("light-estimation"), let light = frame.lightEstimate {
            message["light"] = ["intensity": light.ambientIntensity, "temperature": light.ambientColorTemperature]
        }
        if sendsDepth, enabledFeatures.contains("depth-sensing"),
           let depth = frame.smoothedSceneDepth ?? frame.sceneDepth,
           let payload = XRDepthEncoder.payload(for: depth, frame: frame, viewport: viewport) {
            message["depth"] = payload
        }
        if enabledFeatures.contains("camera-access"), let camera = cameraEncoder.payload(for: frame, viewport: viewport) {
            message["camera"] = camera
        }
        if enabledFeatures.contains(XRProtocolV2.worldMapFeature) {
            message["worldMapping"] = XRWorldMapping.name(of: frame.worldMappingStatus)
        }
        if enabledFeatures.contains(XRProtocolV2.faceTrackingFeature) {
            message["faces"] = faceEncoder.payload(for: frame.anchors.compactMap { $0 as? ARFaceAnchor })
        }
        if enabledFeatures.contains(XRProtocolV2.imageTrackingFeature) {
            message["images"] = XRImageTracking.payload(for: frame.anchors.compactMap { $0 as? ARImageAnchor })
        }
        return message
    }
}

/// A ray the page wants cast against the world every frame.
struct XRHitTestSource {
    /// Rays relative to the viewer move with the camera; others are fixed in world coordinates.
    let isViewerRelative: Bool
    let origin: SIMD3<Float>
    let direction: SIMD3<Float>
    let targets: [ARRaycastQuery.Target]
    /// The most results returned per frame.
    static let maximumResults = 8

    init?(fields: [String: Any]) {
        guard let origin = Self.vector(fields["origin"]), let direction = Self.vector(fields["direction"]),
              simd_length(direction) > 0 else { return nil }
        self.init(
            isViewerRelative: fields["space"] as? String == "viewer",
            origin: origin,
            direction: simd_normalize(direction),
            entityTypes: (fields["entityTypes"] as? [Any] ?? []).compactMap { $0 as? String }
        )
    }

    init(isViewerRelative: Bool, origin: SIMD3<Float>, direction: SIMD3<Float>, entityTypes: [String]) {
        self.isViewerRelative = isViewerRelative
        self.origin = origin
        self.direction = direction
        self.targets = Self.targets(for: entityTypes)
    }

    /// `plane` hits planes ARKit has found; `point` and `mesh` also hit surfaces it estimates from feature points or
    /// the LiDAR mesh.
    static func targets(for entityTypes: [String]) -> [ARRaycastQuery.Target] {
        var targets: [ARRaycastQuery.Target] = []
        if entityTypes.isEmpty || entityTypes.contains("plane") { targets.append(.existingPlaneGeometry) }
        if entityTypes.contains("point") || entityTypes.contains("mesh") { targets.append(.estimatedPlane) }
        return targets
    }

    /// The ray in world coordinates for a viewer pose.
    func worldRay(viewer: simd_float4x4) -> (origin: SIMD3<Float>, direction: SIMD3<Float>) {
        guard isViewerRelative else { return (origin, direction) }
        let o = viewer * SIMD4(origin, 1)
        let d = viewer * SIMD4(direction, 0)
        return (SIMD3(o.x, o.y, o.z), simd_normalize(SIMD3(d.x, d.y, d.z)))
    }

    /// Hit poses, nearest first: positioned on the surface with the Y axis along its normal.
    @MainActor
    func cast(in session: ARSession, viewer: simd_float4x4) -> [simd_float4x4] {
        let ray = worldRay(viewer: viewer)
        let hits = targets.flatMap { target in
            session.raycast(ARRaycastQuery(origin: ray.origin, direction: ray.direction, allowing: target, alignment: .any))
        }
        return hits
            .map { (distance: simd_distance($0.worldTransform.translation, ray.origin), transform: $0.worldTransform) }
            .sorted { $0.distance < $1.distance }
            .prefix(Self.maximumResults)
            .map(\.transform)
    }

    private static func vector(_ value: Any?) -> SIMD3<Float>? {
        guard let array = value as? [Any], array.count == 3 else { return nil }
        let numbers = array.compactMap { ($0 as? NSNumber)?.floatValue }
        return numbers.count == 3 ? SIMD3(numbers[0], numbers[1], numbers[2]) : nil
    }
}
