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
    func testValidFunctionNames() {
        XCTAssertTrue(XRScriptCall.isValidFunctionName("arkitCallback_hitTest_1700000000_42"))
        XCTAssertTrue(XRScriptCall.isValidFunctionName("$cb"))
        XCTAssertTrue(XRScriptCall.isValidFunctionName("_private"))
    }

    func testInvalidFunctionNamesAreRejected() {
        XCTAssertFalse(XRScriptCall.isValidFunctionName(""))
        XCTAssertFalse(XRScriptCall.isValidFunctionName("1abc"))
        XCTAssertFalse(XRScriptCall.isValidFunctionName("alert(1);x"))
        XCTAssertFalse(XRScriptCall.isValidFunctionName("window.cb"))
        XCTAssertFalse(XRScriptCall.isValidFunctionName("cb\u{00E9}"))
        XCTAssertFalse(XRScriptCall.isValidFunctionName(String(repeating: "a", count: 257)))
        XCTAssertNil(XRScriptCall.script(function: "a b", argument: nil))
    }

    func testScriptWithArguments() {
        XCTAssertEqual(XRScriptCall.script(function: "cb", argument: nil), "cb()")
        XCTAssertEqual(XRScriptCall.script(function: "cb", argument: ["granted": true]), #"cb({"granted":true})"#)
        XCTAssertEqual(XRScriptCall.script(function: "cb", argument: "ar_tracking_normal"), #"cb("ar_tracking_normal")"#)
        XCTAssertEqual(XRScriptCall.script(function: "cb", argument: [1, 2]), "cb([1,2])")
    }

    func testNonFiniteNumbersAreNotEncoded() {
        XCTAssertNil(XRScriptCall.script(function: "cb", argument: ["value": Double.nan]))
        XCTAssertNil(XRScriptCall.script(function: "cb", argument: Double.infinity))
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

    func testRequestLevelFromOptions() {
        XCTAssertEqual(XRSessionRequest(origin: "o", options: [:]).requested, .minimal)
        XCTAssertEqual(XRSessionRequest(origin: "o", options: ["worldSensing": true]).requested, .worldSensing)
        let camera = XRSessionRequest(origin: "o", options: ["computer_vision_data": true, "alignEUS": true])
        XCTAssertEqual(camera.requested, .videoCameraAccess)
        XCTAssertTrue(camera.useGeoAlignment)
    }

    func testShowOptionsFromUIObject() {
        XCTAssertEqual(XRShowOptions(uiOptions: nil), .browser)
        let options = XRShowOptions(uiOptions: ["plane": true, "debug": true, "points": false])
        XCTAssertEqual(options, [.planes, .debug])
    }
}

final class XRAnchorStoreTests: XCTestCase {
    func testAddedAndRemovedAreReportedOncePerFrame() {
        var store = XRAnchorStore()
        store.add(id: "a", payload: ["uuid": "a"])
        store.add(id: "b", payload: ["uuid": "b"])
        var changes = store.takeFrameChanges()
        XCTAssertEqual(changes.added.compactMap { $0["uuid"] as? String }, ["a", "b"])
        XCTAssertTrue(changes.removed.isEmpty)

        store.remove(id: "a")
        changes = store.takeFrameChanges()
        XCTAssertTrue(changes.added.isEmpty)
        XCTAssertEqual(changes.removed, ["a"])
        XCTAssertTrue(store.takeFrameChanges().removed.isEmpty)
        XCTAssertEqual(store.currentPayloads().count, 1)
    }

    func testAnchorAddedAndRemovedInSameFrameIsNeverReported() {
        var store = XRAnchorStore()
        store.add(id: "a", payload: [:])
        store.remove(id: "a")
        let changes = store.takeFrameChanges()
        XCTAssertTrue(changes.added.isEmpty)
        XCTAssertTrue(changes.removed.isEmpty)
    }

    func testUpdateIgnoresUnknownAnchorsAndKeepsOrder() {
        var store = XRAnchorStore()
        store.add(id: "a", payload: ["v": 1])
        store.add(id: "b", payload: ["v": 1])
        store.update(id: "a", payload: ["v": 2])
        store.update(id: "zzz", payload: ["v": 3])
        XCTAssertEqual(store.currentPayloads().compactMap { $0["v"] as? Int }, [2, 1])
        XCTAssertFalse(store.contains("zzz"))
    }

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

    func testFilteredPayloads() {
        var store = XRAnchorStore()
        store.add(id: "plane", payload: ["mustSend": false])
        store.add(id: "user", payload: ["mustSend": true])
        let sent = store.currentPayloads { _, payload in (payload["mustSend"] as? Bool) == true }
        XCTAssertEqual(sent.count, 1)
    }
}
