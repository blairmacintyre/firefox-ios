// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit

/// Builds the v1 JSON payloads that describe anchors to the page.
enum XRAnchorPayload {
    enum Kind: String {
        case plane, image, face, anchor
    }

    static func kind(of anchor: ARAnchor) -> Kind {
        switch anchor {
        case is ARPlaneAnchor: return .plane
        case is ARImageAnchor: return .image
        case is ARFaceAnchor: return .face
        default: return .anchor
        }
    }

    /// The ID the page knows the anchor by.
    static func pageID(for anchor: ARAnchor, store: XRAnchorStore) -> String {
        switch anchor {
        case let image as ARImageAnchor:
            return image.referenceImage.name ?? anchor.identifier.uuidString
        case is ARPlaneAnchor, is ARFaceAnchor:
            return anchor.identifier.uuidString
        default:
            return store.userID(forARKitID: anchor.identifier) ?? anchor.identifier.uuidString
        }
    }

    /// Anchors the page created are always sent; system anchors only with world-sensing permission.
    static func isAlwaysSent(_ anchor: ARAnchor) -> Bool {
        kind(of: anchor) == .anchor
    }

    /// A payload for a newly added anchor, including geometry that won't change afterwards.
    static func make(for anchor: ARAnchor, id: String, geometryArrays: Bool) -> [String: Any] {
        var payload: [String: Any] = [
            XRKey.uuid: id,
            XRKey.type: kind(of: anchor).rawValue,
            XRKey.transform: anchor.transform.columnMajorArray,
            XRKey.mustSend: isAlwaysSent(anchor)
        ]
        switch anchor {
        case let plane as ARPlaneAnchor:
            addPlaneData(plane, to: &payload, geometryArrays: geometryArrays)
        case let face as ARFaceAnchor:
            payload[XRKey.blendShapes] = blendShapeArray(face.blendShapes)
            payload[XRKey.geometry] = faceGeometry(face.geometry, includeTopology: true, geometryArrays: geometryArrays)
        default:
            break
        }
        return payload
    }

    /// Updates a payload in place for an anchor that moved or changed shape.
    static func update(_ payload: inout [String: Any], for anchor: ARAnchor, geometryArrays: Bool) {
        payload[XRKey.transform] = anchor.transform.columnMajorArray
        switch anchor {
        case let plane as ARPlaneAnchor:
            addPlaneData(plane, to: &payload, geometryArrays: geometryArrays)
        case let face as ARFaceAnchor:
            payload[XRKey.blendShapes] = blendShapeArray(face.blendShapes)
            payload[XRKey.geometry] = faceGeometry(face.geometry, includeTopology: false, geometryArrays: geometryArrays)
        default:
            break
        }
    }

    // MARK: - Planes

    private static func addPlaneData(_ plane: ARPlaneAnchor, to payload: inout [String: Any], geometryArrays: Bool) {
        payload[XRKey.planeCenter] = plane.center.xyzDictionary
        payload[XRKey.planeExtent] = SIMD3(plane.planeExtent.width, 0, plane.planeExtent.height).xyzDictionary
        payload[XRKey.planeAlignment] = plane.alignment.rawValue
        payload[XRKey.geometry] = planeGeometry(plane.geometry, geometryArrays: geometryArrays)
    }

    static func planeGeometry(_ geometry: ARPlaneGeometry, geometryArrays: Bool) -> [String: Any] {
        [
            "vertexCount": geometry.vertices.count,
            "vertices": points(geometry.vertices, geometryArrays: geometryArrays),
            "textureCoordinateCount": geometry.textureCoordinates.count,
            "textureCoordinates": points(geometry.textureCoordinates, geometryArrays: geometryArrays),
            "triangleCount": geometry.triangleCount,
            "triangleIndices": geometry.triangleIndices.map(Int.init),
            "boundaryVertexCount": geometry.boundaryVertices.count,
            "boundaryVertices": points(geometry.boundaryVertices, geometryArrays: geometryArrays)
        ]
    }

    // MARK: - Faces

    /// Face topology (texture coordinates and triangles) never changes, so it's only sent when the anchor is added.
    static func faceGeometry(_ geometry: ARFaceGeometry, includeTopology: Bool, geometryArrays: Bool) -> [String: Any] {
        var result: [String: Any] = ["vertices": points(geometry.vertices, geometryArrays: geometryArrays)]
        guard includeTopology else { return result }
        result["vertexCount"] = geometry.vertices.count
        result["textureCoordinateCount"] = geometry.textureCoordinates.count
        result["textureCoordinates"] = points(geometry.textureCoordinates, geometryArrays: geometryArrays)
        result["triangleCount"] = geometry.triangleCount
        result["triangleIndices"] = geometry.triangleIndices.map(Int.init)
        return result
    }

    /// The 51 blend shape coefficients, in the fixed order the v1 JS layer indexes them by.
    static let blendShapeOrder: [ARFaceAnchor.BlendShapeLocation] = [
        .browDownLeft, .browDownRight, .browInnerUp, .browOuterUpLeft, .browOuterUpRight,
        .cheekPuff, .cheekSquintLeft, .cheekSquintRight,
        .eyeBlinkLeft, .eyeBlinkRight, .eyeLookDownLeft, .eyeLookDownRight, .eyeLookInLeft, .eyeLookInRight,
        .eyeLookOutLeft, .eyeLookOutRight, .eyeLookUpLeft, .eyeLookUpRight, .eyeSquintLeft, .eyeSquintRight,
        .eyeWideLeft, .eyeWideRight,
        .jawForward, .jawLeft, .jawOpen, .jawRight,
        .mouthClose, .mouthDimpleLeft, .mouthDimpleRight, .mouthFrownLeft, .mouthFrownRight, .mouthFunnel,
        .mouthLeft, .mouthLowerDownLeft, .mouthLowerDownRight, .mouthPressLeft, .mouthPressRight, .mouthPucker,
        .mouthRight, .mouthRollLower, .mouthRollUpper, .mouthShrugLower, .mouthShrugUpper,
        .mouthSmileLeft, .mouthSmileRight, .mouthStretchLeft, .mouthStretchRight,
        .mouthUpperUpLeft, .mouthUpperUpRight, .noseSneerLeft, .noseSneerRight
    ]

    static func blendShapeArray(_ shapes: [ARFaceAnchor.BlendShapeLocation: NSNumber]) -> [Float] {
        blendShapeOrder.map { shapes[$0]?.floatValue ?? 0 }
    }

    // MARK: - Points

    /// Points either as a flat number array (`geometry_arrays`) or as `{x, y, z}` objects.
    static func points(_ values: [SIMD3<Float>], geometryArrays: Bool) -> [Any] {
        geometryArrays ? values.flatMap { [$0.x, $0.y, $0.z] } : values.map { $0.xyzDictionary }
    }

    static func points(_ values: [SIMD2<Float>], geometryArrays: Bool) -> [Any] {
        geometryArrays ? values.flatMap { [$0.x, $0.y] } : values.map { $0.xyDictionary }
    }
}
