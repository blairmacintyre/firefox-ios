// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import simd
import XCTest
@testable import XRKit

final class XRMathTests: XCTestCase {
    func testColumnMajorRoundTrip() throws {
        let values = (0..<16).map(Float.init)
        let matrix = try XCTUnwrap(simd_float4x4(columnMajor: values))
        XCTAssertEqual(matrix.columns.3, SIMD4(12, 13, 14, 15))
        XCTAssertEqual(matrix.columnMajorArray, values)
        XCTAssertEqual(matrix.translation, SIMD3(12, 13, 14))
    }

    func testMatrixFromWrongCountIsNil() {
        XCTAssertNil(simd_float4x4(columnMajor: [1, 2, 3]))
    }

    func testMatrixFromJSONArrayAndKeyedObject() throws {
        let array: [Any] = (0..<16).map { NSNumber(value: Double($0)) }
        let keyed: [String: Any] = Dictionary(uniqueKeysWithValues: (0..<16).map { (String($0), NSNumber(value: $0)) })
        let fromArray = try XCTUnwrap(simd_float4x4(jsonValue: array))
        let fromKeyed = try XCTUnwrap(simd_float4x4(jsonValue: keyed))
        XCTAssertEqual(fromArray, fromKeyed)
        XCTAssertNil(simd_float4x4(jsonValue: "not a matrix"))
        XCTAssertNil(simd_float4x4(jsonValue: ["0": 1]))
    }
}

final class XRScriptCallTests: XCTestCase {
    func testEncoding() {
        XCTAssertEqual(XRScriptCall.encode(["granted": true]), #"{"granted":true}"#)
        XCTAssertEqual(XRScriptCall.encode("normal"), #""normal""#)
        XCTAssertEqual(XRScriptCall.encode([1, 2]), "[1,2]")
    }

    func testNonFiniteNumbersAreNotEncoded() {
        XCTAssertNil(XRScriptCall.encode(["value": Double.nan]))
        XCTAssertNil(XRScriptCall.encode(Double.infinity))
    }
}

final class XRAuthorizationTests: XCTestCase {
    func testOrderingAndCapabilities() {
        XCTAssertFalse(XRAuthorization.denied.allowsSession)
        XCTAssertTrue(XRAuthorization.minimal.allowsSession)
        XCTAssertFalse(XRAuthorization.minimal.allowsWorldSensing)
        XCTAssertTrue(XRAuthorization.worldSensing.allowsWorldSensing)
        XCTAssertFalse(XRAuthorization.worldSensing.allowsCameraImage)
        XCTAssertTrue(XRAuthorization.videoCameraAccess.allowsCameraImage)
        XCTAssertLessThan(XRAuthorization.minimal, .videoCameraAccess)
    }
}

final class XRAnchorStoreTests: XCTestCase {
    func testUserIDsMustBeUnique() {
        var store = XRAnchorStore()
        let first = UUID()
        XCTAssertTrue(store.mapUserID("mine", toARKitID: first))
        XCTAssertFalse(store.mapUserID("mine", toARKitID: UUID()))
        XCTAssertFalse(store.mapUserID("", toARKitID: UUID()))
        XCTAssertEqual(store.arkitID(forUserID: "mine"), first)
        XCTAssertEqual(store.userID(forARKitID: first), "mine")
        store.unmapARKitID(first)
        XCTAssertNil(store.arkitID(forUserID: "mine"))
    }
}
