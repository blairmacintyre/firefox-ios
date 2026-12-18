// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit
import UIKit

/// Bridge protocol v2, spoken by the 2026 `webxr-ios-js` (see its `docs/DESIGN.md`). The page posts
/// `{v: 2, type, id?, ...}` to one message handler; native answers and pushes through `__webxrIOS.receive`.
enum XRProtocolV2 {
    static let handlerName = "webxr"

    /// Session features this build can enable.
    static let supportedFeatures: Set<String> = ["viewer", "local", "local-floor", "unbounded", "dom-overlay"]

    /// The script that hands `message` to the page.
    static func receiveScript(_ message: [String: Any]) -> String? {
        guard let json = XRScriptCall.encode(message) else { return nil }
        return "window.__webxrIOS&&window.__webxrIOS.receive(\(json))"
    }

    /// The features a session gets: all required ones (already checked as supported) and the supported optional ones.
    static func enabledFeatures(required: [String], optional: [String]) -> [String] {
        var seen = Set<String>()
        return (required + optional.filter(supportedFeatures.contains)).filter { seen.insert($0).inserted }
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

    @MainActor
    static func frameMessage(for frame: ARFrame, viewport: XRViewport, controller: XRSessionController) -> [String: Any] {
        let view = frame.camera.viewMatrix(for: viewport.orientation)
        var message: [String: Any] = [
            "type": "frame",
            "timestamp": XRFrameSync<ARFrame>.pageTimestamp(frame.timestamp),
            "viewer": view.inverse.columnMajorArray,
            "projection": controller.projectionMatrix(for: frame, viewport: viewport).columnMajorArray,
            "viewport": ["width": viewport.size.width, "height": viewport.size.height],
            "tracking": trackingName(XRTrackingStatus(frame.camera.trackingState))
        ]
        if let floor = floorHeight(in: frame) { message["floor"] = floor }
        return message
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
        protocolVersion = 2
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
        default:
            replyError(id, name: "NotSupportedError", message: "Unknown message \"\(type)\"")
        }
    }

    func push(_ message: [String: Any]) {
        guard let script = XRProtocolV2.receiveScript(message) else { return }
        evaluateScript(script)
    }

    private func reply(_ id: Int?, result: [String: Any]) {
        guard let id else { return }
        push(["type": "reply", "id": id, "ok": true, "result": result])
    }

    private func replyError(_ id: Int?, name: String, message: String) {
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
                "lidar": ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth),
                "frontCamera": XRPageSession.supportsCameraSwitching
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
        guard !isActive else {
            return replyError(id, name: "InvalidStateError", message: "A session is already running")
        }
        guard let url = currentURL(), let origin = Self.origin(of: url) else {
            return replyError(id, name: "SecurityError", message: "No web page is loaded")
        }
        let request = XRSessionRequest(origin: origin, requested: .minimal, useGeoAlignment: false)
        Task { [weak self] in
            guard let self, let delegate = self.delegate else { return }
            let granted = await delegate.pageSession(self, authorizationFor: request)
            guard granted.allowsSession else {
                return self.replyError(id, name: "NotAllowedError", message: "The user did not allow the session")
            }
            guard !self.isActive else {
                return self.replyError(id, name: "InvalidStateError", message: "A session is already running")
            }
            let enabled = XRProtocolV2.enabledFeatures(required: required, optional: optional)
            self.hasDOMOverlay = enabled.contains("dom-overlay")
            self.startSession(request: request, granted: granted)
            self.reply(id, result: ["enabledFeatures": enabled])
        }
    }
}
