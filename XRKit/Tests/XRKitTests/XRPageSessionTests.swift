// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit
import XCTest
@testable import XRKit

@MainActor
private final class MockEvaluator: XRScriptEvaluator {
    var scripts: [String] = []

    func evaluateXRScript(_ script: String) {
        scripts.append(script)
    }

    func calls(to function: String) -> [String] {
        scripts.filter { $0.hasPrefix(function + "(") }
    }
}

@MainActor
private final class MockDelegate: XRPageSessionDelegate {
    var answer: XRAuthorization = .denied
    var requests: [XRSessionRequest] = []
    var answered: XCTestExpectation?

    func pageSession(_ session: XRPageSession, authorizationFor request: XRSessionRequest) async -> XRAuthorization {
        requests.append(request)
        defer { answered?.fulfill() }
        return answer
    }

    func pageSessionDidStart(_ session: XRPageSession) {}
    func pageSessionDidEnd(_ session: XRPageSession) {}
    func pageSession(_ session: XRPageSession, didUpdateStatusMessage message: String?) {}
}

@MainActor
final class XRPageSessionTests: XCTestCase {
    private var evaluator = MockEvaluator()
    private var delegate = MockDelegate()
    private var url: URL?

    override func setUp() async throws {
        try await super.setUp()
        evaluator = MockEvaluator()
        delegate = MockDelegate()
        url = URL(string: "https://example.com:8443/demo/index.html")
    }

    override func tearDown() async throws {
        url = nil
        try await super.tearDown()
    }

    private func makeSession() throws -> XRPageSession {
        let origin: @MainActor () -> URL? = { [weak self] in self?.url }
        guard let session = XRPageSession(evaluator: evaluator, origin: origin, allowsWorldMapAccess: false)
        else { throw XCTSkip("Metal is not available") }
        session.delegate = delegate
        return session
    }

    func testOrigin() {
        XCTAssertEqual(XRPageSession.origin(of: URL(string: "https://a.example/x")!), "https://a.example")
        XCTAssertEqual(XRPageSession.origin(of: URL(string: "http://192.168.1.2:8080/")!), "http://192.168.1.2:8080")
        XCTAssertNil(XRPageSession.origin(of: URL(string: "about:blank")!))
    }

    func testInitARAnswersWithSessionIDNotDeviceID() throws {
        let session = try makeSession()
        session.handleMessage(named: "initAR", body: ["options": ["ui": ["plane": true]], "callback": "arkitCallback0"])
        let reply = try XCTUnwrap(evaluator.calls(to: "arkitCallback0").first)
        XCTAssertTrue(reply.contains("deviceUUID"))
        if let vendorID = UIDevice.current.identifierForVendor?.uuidString {
            XCTAssertFalse(reply.contains(vendorID))
        }
        XCTAssertTrue(session.showOptions.contains(.planes))
    }

    func testInvalidCallbackNamesAreNeverCalled() throws {
        let session = try makeSession()
        session.handleMessage(named: "initAR", body: ["options": [:], "callback": "alert(document.cookie)"])
        XCTAssertTrue(evaluator.scripts.isEmpty)
    }

    func testRequestSessionWithoutDataCallbackFails() throws {
        let session = try makeSession()
        session.handleMessage(named: "requestSession", body: ["options": [:], "data_callback": "bad name", "callback": "cb"])
        XCTAssertEqual(evaluator.calls(to: "cb").first, #"cb({"error":"not data_callback parameter"})"#)
        XCTAssertTrue(delegate.requests.isEmpty)
    }

    func testDeniedRequestReportsNoAccessAndDoesNotStart() async throws {
        let session = try makeSession()
        delegate.answer = .denied
        delegate.answered = expectation(description: "asked")
        session.handleMessage(named: "requestSession", body: [
            "options": ["worldSensing": true], "data_callback": "onData", "callback": "cb"
        ])
        await fulfillment(of: [delegate.answered!], timeout: 2)
        await Task.yield()
        XCTAssertEqual(delegate.requests.first?.origin, "https://example.com:8443")
        XCTAssertEqual(delegate.requests.first?.requested, .worldSensing)
        XCTAssertFalse(session.isActive)
        let reply = try XCTUnwrap(evaluator.calls(to: "cb").first)
        XCTAssertTrue(reply.contains(#""webXRAccess":false"#))
    }

    func testHitTestBeforeSessionReturnsNoResults() throws {
        let session = try makeSession()
        session.handleMessage(named: "hitTest", body: ["x": 0.5, "y": 0.5, "type": 32, "callback": "hit"])
        XCTAssertEqual(evaluator.calls(to: "hit"), ["hit([])"])
    }

    func testWorldMapIsRefusedWhenNotAllowed() throws {
        let session = try makeSession()
        session.handleMessage(named: "getWorldMap", body: ["callback": "map"])
        let reply = try XCTUnwrap(evaluator.calls(to: "map").first)
        XCTAssertTrue(reply.contains(#""saved":false"#))
    }

    // MARK: - Protocol v2

    private func v2Replies() -> [String] {
        evaluator.scripts.filter { $0.hasPrefix("window.__webxrIOS&&window.__webxrIOS.receive(") }
    }

    func testV2HelloRepliesThroughReceive() throws {
        let session = try makeSession()

        session.handleMessage(named: "webxr", body: ["v": 2, "type": "hello", "id": 7, "versions": [2]])

        let reply = try XCTUnwrap(v2Replies().first)
        XCTAssertTrue(reply.contains(#""id":7"#))
        XCTAssertTrue(reply.contains(#""version":2"#))
        XCTAssertTrue(reply.contains(#""ok":true"#))
        XCTAssertEqual(session.protocolVersion, 2)
    }

    func testV2UnsupportedRequiredFeatureIsRejectedWithoutAsking() throws {
        let session = try makeSession()

        session.handleMessage(named: "webxr", body: [
            "v": 2, "type": "requestSession", "id": 1, "mode": "immersive-ar",
            "requiredFeatures": ["viewer", "local", "teleportation"], "optionalFeatures": []
        ])

        let reply = try XCTUnwrap(v2Replies().first)
        XCTAssertTrue(reply.contains(#""name":"NotSupportedError""#))
        XCTAssertTrue(delegate.requests.isEmpty)
    }

    func testV2DeniedRequestRepliesNotAllowed() async throws {
        let session = try makeSession()
        delegate.answer = .denied
        delegate.answered = expectation(description: "asked")

        session.handleMessage(named: "webxr", body: [
            "v": 2, "type": "requestSession", "id": 2, "mode": "immersive-ar",
            "requiredFeatures": ["viewer", "local"], "optionalFeatures": ["dom-overlay"]
        ])
        await fulfillment(of: [delegate.answered!], timeout: 2)
        await Task.yield()

        XCTAssertEqual(delegate.requests.first?.origin, "https://example.com:8443")
        XCTAssertFalse(session.isActive)
        let reply = try XCTUnwrap(v2Replies().first)
        XCTAssertTrue(reply.contains(#""name":"NotAllowedError""#))
    }

    func testV2EnabledFeaturesKeepRequiredAndSupportedOptional() {
        XCTAssertEqual(
            XRProtocolV2.enabledFeatures(
                required: ["viewer", "local"],
                optional: ["local", "dom-overlay", "hit-test", "depth-sensing"],
                authorization: .worldSensing
            ),
            ["viewer", "local", "dom-overlay", "hit-test"]
        )
    }

    func testV2OptionalWorldFeaturesNeedWorldSensing() {
        XCTAssertEqual(
            XRProtocolV2.enabledFeatures(
                required: ["viewer"], optional: ["hit-test", "anchors", "dom-overlay"], authorization: .minimal
            ),
            ["viewer", "dom-overlay"]
        )
    }

    func testV2HitTestAsksForWorldSensing() {
        XCTAssertEqual(XRProtocolV2.requestedAuthorization(required: ["local"], optional: ["anchors"]), .worldSensing)
        XCTAssertEqual(XRProtocolV2.requestedAuthorization(required: ["local"], optional: ["dom-overlay"]), .minimal)
    }

    func testV2RequiredWorldFeatureIsRefusedWithMinimalPermission() async throws {
        let session = try makeSession()
        delegate.answer = .minimal
        delegate.answered = expectation(description: "asked")

        session.handleMessage(named: "webxr", body: [
            "v": 2, "type": "requestSession", "id": 3, "mode": "immersive-ar",
            "requiredFeatures": ["viewer", "local", "hit-test"], "optionalFeatures": []
        ])
        await fulfillment(of: [delegate.answered!], timeout: 2)
        await Task.yield()

        XCTAssertEqual(delegate.requests.first?.requested, .worldSensing)
        XCTAssertFalse(session.isActive)
        XCTAssertTrue(try XCTUnwrap(v2Replies().first).contains(#""name":"NotAllowedError""#))
    }

    func testV2HitTestSourcesAreStoredAndCancelled() throws {
        let session = try makeSession()
        let ray: [String: Any] = ["origin": [0, 0, 0], "direction": [0, 0, -2], "space": "viewer", "entityTypes": ["plane"]]

        session.handleMessage(named: "webxr", body: ray.merging(["v": 2, "type": "hitTestSource", "sourceId": 4]) { $1 })
        XCTAssertEqual(session.hitTestSources[4]?.direction, SIMD3(0, 0, -1))

        session.handleMessage(named: "webxr", body: ["v": 2, "type": "cancelHitTestSource", "sourceId": 4])
        XCTAssertNil(session.hitTestSources[4])
    }

    func testHitTestRayFollowsTheViewer() {
        let source = XRHitTestSource(
            isViewerRelative: true, origin: .zero, direction: SIMD3(0, 0, -1), entityTypes: ["plane"]
        )
        var viewer = matrix_identity_float4x4
        viewer.columns.3 = SIMD4(1, 2, 3, 1)

        let ray = source.worldRay(viewer: viewer)

        XCTAssertEqual(ray.origin, SIMD3(1, 2, 3))
        XCTAssertEqual(ray.direction, SIMD3(0, 0, -1))
    }

    func testHitTestEntityTypesMapToRaycastTargets() {
        XCTAssertEqual(XRHitTestSource.targets(for: ["plane"]), [.existingPlaneGeometry])
        XCTAssertEqual(XRHitTestSource.targets(for: ["point", "plane"]), [.existingPlaneGeometry, .estimatedPlane])
    }

    func testV2TrackingNames() {
        XCTAssertEqual(XRProtocolV2.trackingName(.normal), "normal")
        XCTAssertEqual(XRProtocolV2.trackingName(.excessiveMotion), "limited")
        XCTAssertEqual(XRProtocolV2.trackingName(.relocalizing), "relocalizing")
    }

    func testV2ReceiveScriptEncodesTheMessage() {
        XCTAssertEqual(
            XRProtocolV2.receiveScript(["type": "visibility"]),
            #"window.__webxrIOS&&window.__webxrIOS.receive({"type":"visibility"})"#
        )
    }

    func testUnknownMessagesAreIgnored() throws {
        let session = try makeSession()
        session.handleMessage(named: "somethingElse", body: ["callback": "cb"])
        XCTAssertTrue(evaluator.scripts.isEmpty)
    }
}
