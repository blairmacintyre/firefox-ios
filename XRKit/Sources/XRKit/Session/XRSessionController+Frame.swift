// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit

/// How the page's view relates to the camera image, needed for projection matrices and hit tests.
struct XRViewport {
    let size: CGSize
    let orientation: UIInterfaceOrientation
}

extension XRSessionController {
    // MARK: - Frame data

    /// The v1 per-frame update: pose, projection, light and the anchors that changed since the last frame.
    func frameData(for frame: ARFrame, viewport: XRViewport) -> [String: Any] {
        var data: [String: Any] = [
            XRKey.timestamp: XRFrameSync<ARFrame>.pageTimestamp(frame.timestamp),
            XRKey.worldMappingStatus: Self.worldMappingStatusName(frame.worldMappingStatus),
            XRKey.geoaligned: configuration.worldAlignment == .gravityAndHeading,
            XRKey.videoAccess: authorization.allowsCameraImage
        ]
        if requestFlag(XRKey.lightIntensity) {
            addLightEstimate(frame.lightEstimate, to: &data)
        }
        if requestFlag(XRKey.camera) {
            let view = frame.camera.viewMatrix(for: viewport.orientation)
            data[XRKey.projectionCamera] = projectionMatrix(for: frame, viewport: viewport).columnMajorArray
            data[XRKey.cameraTransform] = view.inverse.columnMajorArray
            data[XRKey.cameraView] = view.columnMajorArray
        }
        if requestFlag(XRKey.objects) {
            data[XRKey.objects] = anchors.currentPayloads { _, payload in
                self.authorization.allowsWorldSensing || (payload[XRKey.mustSend] as? Bool) == true
            }
            let changes = anchors.takeFrameChanges()
            data[XRKey.newObjects] = changes.added
            data[XRKey.removedObjects] = changes.removed
        }
        return data
    }

    func projectionMatrix(for frame: ARFrame, viewport: XRViewport) -> simd_float4x4 {
        frame.camera.projectionMatrix(
            for: viewport.orientation,
            viewportSize: viewport.size,
            zNear: CGFloat(XRProjection.zNear),
            zFar: CGFloat(XRProjection.zFar)
        )
    }

    private func requestFlag(_ key: String) -> Bool {
        (requestOptions[key] as? Bool) ?? false
    }

    /// Real light estimates need world-sensing permission; otherwise the page gets ARKit's neutral 1000 lumens.
    private func addLightEstimate(_ estimate: ARLightEstimate?, to data: inout [String: Any]) {
        guard authorization.allowsWorldSensing, let estimate else {
            data[XRKey.lightIntensity] = 1000
            return
        }
        var light: [String: Any] = [
            XRKey.lightIntensity: estimate.ambientIntensity,
            XRKey.ambientColorTemperature: estimate.ambientColorTemperature
        ]
        if let directional = estimate as? ARDirectionalLightEstimate {
            light[XRKey.primaryLightDirection] = directional.primaryLightDirection.xyzDictionary
            light[XRKey.primaryLightIntensity] = directional.primaryLightIntensity
        }
        data[XRKey.lightIntensity] = estimate.ambientIntensity
        data[XRKey.light] = light
    }

    nonisolated static func worldMappingStatusName(_ status: ARFrame.WorldMappingStatus) -> String {
        switch status {
        case .notAvailable: return "ar_worldmapping_not_available"
        case .limited: return "ar_worldmapping_limited"
        case .extending: return "ar_worldmapping_extending"
        case .mapped: return "ar_worldmapping_mapped"
        @unknown default: return "ar_worldmapping_not_available"
        }
    }

    // MARK: - Camera image

    /// The v1 `onComputerVisionData` body: the downscaled camera image plus matching camera parameters.
    func cameraImageData(for frame: ARFrame, viewport: XRViewport) -> [String: Any]? {
        guard authorization.allowsCameraImage, let image = cameraImageEncoder.encode(frame.capturedImage) else {
            return nil
        }
        var intrinsics = frame.camera.intrinsics
        intrinsics.columns.0 /= image.scaleFactor
        intrinsics.columns.1 /= image.scaleFactor
        intrinsics.columns.2 /= image.scaleFactor
        intrinsics.columns.2.z = 1
        let view = frame.camera.viewMatrix(for: viewport.orientation)
        let resolution = frame.camera.imageResolution
        let camera: [String: Any] = [
            "cameraImageResolution": ["width": resolution.width, "height": resolution.height],
            "cameraIntrinsics": intrinsics.columnMajorArray,
            "projectionMatrix": projectionMatrix(for: frame, viewport: viewport).columnMajorArray,
            "viewMatrix": view.columnMajorArray,
            "inverse_viewMatrix": view.inverse.columnMajorArray,
            "interfaceOrientation": viewport.orientation.rawValue
        ]
        let buffers: [[String: Any]] = [
            Self.bufferDescription(size: image.lumaSize, bytesPerPixel: 1, base64: image.luma),
            Self.bufferDescription(size: image.chromaSize, bytesPerPixel: 2, base64: image.chroma)
        ]
        let frameInfo: [String: Any] = [
            XRKey.timestamp: XRFrameSync<ARFrame>.pageTimestamp(frame.timestamp),
            "buffers": buffers,
            "pixelFormatType": "kCVPixelFormatType_420YpCbCr8BiPlanarFullRange"
        ]
        return ["frame": frameInfo, "camera": camera]
    }

    private static func bufferDescription(size: CGSize, bytesPerPixel: Int, base64: String) -> [String: Any] {
        [
            "size": [
                "width": Int(size.width),
                "height": Int(size.height),
                "bytesPerRow": Int(size.width) * bytesPerPixel,
                "bytesPerPixel": bytesPerPixel
            ],
            "buffer": base64
        ]
    }

    // MARK: - Hit testing

    /// Raycasts from a point given in normalized view coordinates (0...1, origin top left).
    ///
    /// `types` is the v1 bit mask, which follows the old `ARHitTestResult.ResultType` values; each result
    /// reports the bit of the target that produced it.
    func hitTest(normalizedViewPoint point: CGPoint, types: Int, frame: ARFrame, viewport: XRViewport) -> [[String: Any]] {
        let toImage = frame.displayTransform(for: viewport.orientation, viewportSize: viewport.size).inverted()
        let imagePoint = point.applying(toImage)
        let cameraPosition = frame.camera.transform.translation
        var results: [(distance: Float, payload: [String: Any])] = []
        for target in XRHitTestTarget.targets(for: types) {
            let query = frame.raycastQuery(from: imagePoint, allowing: target.target, alignment: target.alignment)
            for result in session.raycast(query) {
                let distance = simd_distance(result.worldTransform.translation, cameraPosition)
                results.append((distance, hitTestPayload(result, type: target.typeBit, distance: distance)))
            }
        }
        return results.sorted { $0.distance < $1.distance }.map(\.payload)
    }

    private func hitTestPayload(_ result: ARRaycastResult, type: Int, distance: Float) -> [String: Any] {
        var payload: [String: Any] = [
            XRKey.type: type,
            XRKey.worldTransform: result.worldTransform.columnMajorArray,
            XRKey.distance: distance,
            XRKey.uuid: ""
        ]
        if let anchor = result.anchor {
            payload[XRKey.uuid] = XRAnchorPayload.pageID(for: anchor, store: anchors)
            payload[XRKey.localTransform] = (anchor.transform.inverse * result.worldTransform).columnMajorArray
            if let plane = anchor as? ARPlaneAnchor {
                payload[XRKey.anchorCenter] = plane.center.xyzDictionary
                payload[XRKey.anchorExtent] = SIMD3(plane.planeExtent.width, 0, plane.planeExtent.height).xyzDictionary
                payload[XRKey.anchorTransform] = plane.transform.columnMajorArray
            }
        } else {
            payload[XRKey.localTransform] = result.worldTransform.columnMajorArray
        }
        return payload
    }
}

/// Maps the v1 hit-test bit mask onto ARKit raycast targets.
struct XRHitTestTarget: Equatable {
    static let featurePoint = 1
    static let estimatedHorizontalPlane = 2
    static let estimatedVerticalPlane = 4
    static let existingPlane = 8
    static let existingPlaneUsingExtent = 16
    static let existingPlaneUsingGeometry = 32

    let target: ARRaycastQuery.Target
    let alignment: ARRaycastQuery.TargetAlignment
    let typeBit: Int

    /// Feature points have no raycast equivalent, so they map to an estimated plane of any alignment.
    static func targets(for types: Int) -> [XRHitTestTarget] {
        var targets: [XRHitTestTarget] = []
        if types & existingPlaneUsingGeometry != 0 || types & existingPlaneUsingExtent != 0 {
            let bit = types & existingPlaneUsingGeometry != 0 ? existingPlaneUsingGeometry : existingPlaneUsingExtent
            targets.append(XRHitTestTarget(target: .existingPlaneGeometry, alignment: .any, typeBit: bit))
        }
        if types & existingPlane != 0 {
            targets.append(XRHitTestTarget(target: .existingPlaneInfinite, alignment: .any, typeBit: existingPlane))
        }
        if types & estimatedHorizontalPlane != 0 {
            let horizontal = estimatedHorizontalPlane
            targets.append(XRHitTestTarget(target: .estimatedPlane, alignment: .horizontal, typeBit: horizontal))
        }
        if types & estimatedVerticalPlane != 0 {
            targets.append(XRHitTestTarget(target: .estimatedPlane, alignment: .vertical, typeBit: estimatedVerticalPlane))
        }
        if types & featurePoint != 0, types & (estimatedHorizontalPlane | estimatedVerticalPlane) == 0 {
            targets.append(XRHitTestTarget(target: .estimatedPlane, alignment: .any, typeBit: featurePoint))
        }
        return targets
    }
}
