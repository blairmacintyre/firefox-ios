// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import simd

extension simd_float4x4 {
    /// Column-major array of the 16 elements, the layout WebGL and the JS layer expect.
    var columnMajorArray: [Float] {
        [columns.0, columns.1, columns.2, columns.3].flatMap { [$0.x, $0.y, $0.z, $0.w] }
    }

    /// Builds a matrix from 16 column-major values. Returns nil when there aren't exactly 16.
    init?(columnMajor values: [Float]) {
        guard values.count == 16 else { return nil }
        self.init(
            SIMD4(values[0], values[1], values[2], values[3]),
            SIMD4(values[4], values[5], values[6], values[7]),
            SIMD4(values[8], values[9], values[10], values[11]),
            SIMD4(values[12], values[13], values[14], values[15])
        )
    }

    /// Reads a matrix sent by the v1 JS layer: either an array of 16 numbers, or an object keyed "0" to "15".
    init?(jsonValue: Any?) {
        if let array = jsonValue as? [Any] {
            let numbers = array.compactMap { ($0 as? NSNumberConvertible)?.floatValue }
            self.init(columnMajor: numbers)
        } else if let object = jsonValue as? [String: Any] {
            let numbers = (0..<16).compactMap { (object[String($0)] as? NSNumberConvertible)?.floatValue }
            self.init(columnMajor: numbers)
        } else {
            return nil
        }
    }

    var translation: SIMD3<Float> {
        SIMD3(columns.3.x, columns.3.y, columns.3.z)
    }
}

extension simd_float3x3 {
    var columnMajorArray: [Float] {
        [columns.0, columns.1, columns.2].flatMap { [$0.x, $0.y, $0.z] }
    }
}

extension SIMD3 where Scalar == Float {
    var xyzDictionary: [String: Float] {
        ["x": x, "y": y, "z": z]
    }
}

extension SIMD2 where Scalar == Float {
    var xyDictionary: [String: Float] {
        ["x": x, "y": y]
    }
}

/// Numbers arriving from `WKScriptMessage` bodies are `NSNumber`s; this lets parsing accept any numeric type.
protocol NSNumberConvertible {
    var floatValue: Float { get }
}

extension Double: NSNumberConvertible {
    var floatValue: Float { Float(self) }
}

extension Float: NSNumberConvertible {
    var floatValue: Float { self }
}

extension Int: NSNumberConvertible {
    var floatValue: Float { Float(self) }
}

extension NSNumber: NSNumberConvertible {}
