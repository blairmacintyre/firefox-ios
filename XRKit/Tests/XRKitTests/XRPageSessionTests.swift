// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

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

    func testUnknownMessagesAreIgnored() throws {
        let session = try makeSession()
        session.handleMessage(named: "somethingElse", body: ["callback": "cb"])
        XCTAssertTrue(evaluator.scripts.isEmpty)
    }
}
