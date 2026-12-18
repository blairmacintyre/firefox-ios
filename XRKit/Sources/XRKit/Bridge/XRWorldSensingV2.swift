// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit

/// Sends protocol v2 pages the planes that appeared, changed or went away since the previous frame.
struct XRPlaneTracker {
    struct Plane: Equatable {
        let transform: simd_float4x4
        /// The outline as x, z pairs in the plane's own space.
        let polygon: [Float]
        let orientation: String
        let label: String?

        var payload: [String: Any] {
            var payload: [String: Any] = [
                "transform": transform.columnMajorArray,
                "polygon": polygon,
                "orientation": orientation
            ]
            if let label { payload["label"] = label }
            return payload
        }
    }

    private var sent: [String: Plane] = [:]

    /// `{updated, removed}` for the planes now tracked, or nil when nothing changed.
    mutating func changes(for planes: [String: Plane]) -> [String: Any]? {
        let removed = sent.keys.filter { planes[$0] == nil }.sorted()
        let updated = planes.filter { sent[$0.key] != $0.value }.sorted { $0.key < $1.key }
        guard !removed.isEmpty || !updated.isEmpty else { return nil }
        sent = planes
        var changes: [String: Any] = [:]
        if !updated.isEmpty { changes["updated"] = updated.map { id, plane in plane.payload.merging(["id": id]) { $1 } } }
        if !removed.isEmpty { changes["removed"] = removed }
        return changes
    }

    mutating func reset() {
        sent.removeAll()
    }

    static func plane(_ anchor: ARPlaneAnchor) -> Plane {
        Plane(
            transform: anchor.transform,
            polygon: anchor.geometry.boundaryVertices.flatMap { [$0.x, $0.z] },
            orientation: anchor.alignment == .vertical ? "vertical" : "horizontal",
            label: ARPlaneAnchor.isClassificationSupported ? label(for: anchor.classification) : nil
        )
    }

    static func planes(in frame: ARFrame) -> [String: Plane] {
        var planes: [String: Plane] = [:]
        for case let anchor as ARPlaneAnchor in frame.anchors {
            planes[anchor.identifier.uuidString] = plane(anchor)
        }
        return planes
    }

    /// The WebXR semantic label for an ARKit classification.
    static func label(for classification: ARPlaneAnchor.Classification) -> String? {
        switch classification {
        case .wall: return "wall"
        case .floor: return "floor"
        case .ceiling: return "ceiling"
        case .table: return "table"
        case .window: return "window"
        case .door: return "door"
        case .seat: return "other"
        case .none: return nil
        @unknown default: return "other"
        }
    }
}

/// A pixel buffer's values, row by row.
struct XRPixelGrid<Value> {
    let width: Int
    let height: Int
    let values: [Value]
}

/// Packs LiDAR depth for protocol v2 pages.
enum XRDepthEncoder {
    /// Unsigned millimetres, as the JS layer expects; 0 means no depth.
    static func millimetres(_ meters: Float) -> UInt16 {
        guard meters.isFinite, meters > 0 else { return 0 }
        return UInt16(min(meters * 1000, Float(UInt16.max)).rounded())
    }

    /// The column-major 4×4 matrix for a 2D affine transform of normalized coordinates.
    static func matrix(for transform: CGAffineTransform) -> [Float] {
        [
            Float(transform.a), Float(transform.b), 0, 0,
            Float(transform.c), Float(transform.d), 0, 0,
            0, 0, 1, 0,
            Float(transform.tx), Float(transform.ty), 0, 1
        ]
    }

    /// Little-endian millimetres for a depth map in metres; low-confidence pixels become 0.
    static func encode(meters: [Float], confidence: [UInt8]?) -> Data {
        var data = Data(capacity: meters.count * 2)
        for (index, value) in meters.enumerated() {
            let trusted = confidence.map { index < $0.count && $0[index] > UInt8(ARConfidenceLevel.low.rawValue) } ?? true
            let mm = trusted ? millimetres(value) : 0
            data.append(UInt8(mm & 0xff))
            data.append(UInt8(mm >> 8))
        }
        return data
    }

    /// The `depth` message for a frame, mapped to the viewport the page renders.
    static func payload(for depth: ARDepthData, frame: ARFrame, viewport: XRViewport) -> [String: Any]? {
        guard let meters = floats(depth.depthMap) else { return nil }
        let confidence = depth.confidenceMap.flatMap(bytes)
        let fromView = frame.displayTransform(for: viewport.orientation, viewportSize: viewport.size).inverted()
        return [
            "width": meters.width,
            "height": meters.height,
            "data": encode(meters: meters.values, confidence: confidence).base64EncodedString(),
            "normDepthBufferFromNormView": matrix(for: fromView)
        ]
    }

    private static func floats(_ buffer: CVPixelBuffer) -> XRPixelGrid<Float>? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_DepthFloat32 else { return nil }
        return read(buffer, as: Float.self)
    }

    private static func bytes(_ buffer: CVPixelBuffer) -> [UInt8]? {
        read(buffer, as: UInt8.self)?.values
    }

    private static func read<T>(_ buffer: CVPixelBuffer, as type: T.Type) -> XRPixelGrid<T>? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        var values: [T] = []
        values.reserveCapacity(width * height)
        for row in 0..<height {
            let pointer = (base + row * rowBytes).assumingMemoryBound(to: T.self)
            values.append(contentsOf: UnsafeBufferPointer(start: pointer, count: width))
        }
        return XRPixelGrid(width: width, height: height, values: values)
    }
}
