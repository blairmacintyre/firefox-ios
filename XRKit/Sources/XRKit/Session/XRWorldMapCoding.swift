// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit

/// Converts `ARWorldMap`s to and from the base64 string the v1 JS layer stores.
///
/// The format is a secure keyed archive, compressed with raw DEFLATE (`COMPRESSION_ZLIB`), then base64.
/// It matches maps saved by the 2020 WebXR Viewer.
enum XRWorldMapCoding {
    static func compress(_ data: Data) -> Data? {
        try? (data as NSData).compressed(using: .zlib) as Data
    }

    static func decompress(_ data: Data) -> Data? {
        try? (data as NSData).decompressed(using: .zlib) as Data
    }

    static func encode(_ map: ARWorldMap) -> String? {
        guard let archive = try? NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true),
              let compressed = compress(archive)
        else { return nil }
        return compressed.base64EncodedString()
    }

    static func decode(_ string: String) -> ARWorldMap? {
        guard let compressed = Data(base64Encoded: string, options: .ignoreUnknownCharacters),
              let archive = decompress(compressed)
        else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: archive)
    }

    /// What the page gets back from `getWorldMap`. Sendable, so it can be built where ARKit delivers the map.
    struct Summary: Sendable {
        let encoded: String
        let anchors: [(name: String, transform: [Float])]
        let center: SIMD3<Float>
        let extent: SIMD3<Float>
        let featureCount: Int

        init?(map: ARWorldMap) {
            guard let encoded = XRWorldMapCoding.encode(map) else { return nil }
            self.encoded = encoded
            anchors = map.anchors.compactMap { anchor in
                anchor.name.map { ($0, anchor.transform.columnMajorArray) }
            }
            center = map.center
            extent = map.extent
            featureCount = map.rawFeaturePoints.points.count
        }

        var responsePayload: [String: Any] {
            [
                "worldMap": encoded,
                "anchors": anchors.map { ["name": $0.name, "transform": $0.transform] as [String: Any] },
                "center": center.xyzDictionary,
                "extent": extent.xyzDictionary,
                "featureCount": featureCount
            ]
        }
    }
}
