// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit

/// Encodes tracked faces for the page: pose, mesh vertices, blend shapes and eyes every frame, and the mesh's
/// triangles and texture coordinates once per face, since they never change.
struct XRFaceEncoder {
    private var facesWithTopology: Set<UUID> = []

    mutating func payload(for anchors: [ARFaceAnchor]) -> [[String: Any]] {
        let tracked = anchors.filter(\.isTracked)
        facesWithTopology.formIntersection(anchors.map(\.identifier))
        return tracked.map { anchor in
            let geometry = anchor.geometry
            var face: [String: Any] = [
                "id": anchor.identifier.uuidString,
                "transform": anchor.transform.columnMajorArray,
                "vertices": Self.base64(packing: geometry.vertices),
                "blendShapes": Dictionary(
                    uniqueKeysWithValues: anchor.blendShapes.map {
                        (Self.blendShapeName($0.key.rawValue), $0.value.floatValue)
                    }
                ),
                "leftEye": anchor.leftEyeTransform.columnMajorArray,
                "rightEye": anchor.rightEyeTransform.columnMajorArray,
                "lookAt": [anchor.lookAtPoint.x, anchor.lookAtPoint.y, anchor.lookAtPoint.z]
            ]
            if facesWithTopology.insert(anchor.identifier).inserted {
                face["indices"] = Self.base64(geometry.triangleIndices)
                face["uvs"] = Self.base64(geometry.textureCoordinates)
            }
            return face
        }
    }

    /// ARKit's documented name for a blend shape, such as "eyeBlinkLeft", from its raw value, such as "eyeBlink_L".
    static func blendShapeName(_ rawValue: String) -> String {
        if rawValue.hasSuffix("_L") { return rawValue.dropLast(2) + "Left" }
        if rawValue.hasSuffix("_R") { return rawValue.dropLast(2) + "Right" }
        return rawValue
    }

    /// Vertices as tightly packed little-endian float x, y, z triples (`SIMD3<Float>` is padded to 16 bytes).
    static func base64(packing vertices: [SIMD3<Float>]) -> String {
        var floats = [Float]()
        floats.reserveCapacity(vertices.count * 3)
        for vertex in vertices { floats.append(contentsOf: [vertex.x, vertex.y, vertex.z]) }
        return base64(floats)
    }

    static func base64<T>(_ values: [T]) -> String {
        values.withUnsafeBytes { Data($0) }.base64EncodedString()
    }
}
