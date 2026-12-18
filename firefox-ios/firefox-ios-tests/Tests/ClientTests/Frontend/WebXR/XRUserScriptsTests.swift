// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import WebKit
import XCTest
import XRKit

@testable import Client

@MainActor
final class XRUserScriptsTests: XCTestCase {
    func test_stub_isBundledForPageWorldMainFrameAtDocumentStart() throws {
        let stub = try XCTUnwrap(XRUserScripts.stub)

        XCTAssertEqual(stub.injectionTime, .atDocumentStart)
        XCTAssertTrue(stub.isForMainFrameOnly)
        XCTAssertFalse(stub.source.contains("__WEBXR_SUPPORTED__"))
        XCTAssertTrue(stub.source.contains(XRContentScript.loadPolyfillMessage))
        XCTAssertTrue(stub.source.contains(XRUserScripts.polyfillLoadedCallback))
    }

    func test_legacyPolyfill_isNotBundled() {
        XCTAssertNil(Bundle.main.url(forResource: "WebXRPolyfill", withExtension: "js"))
    }

    func test_polyfillLoadedScript_callsStubCallback() {
        let script = XRUserScripts.polyfillLoadedScript(succeeded: false)

        XCTAssertTrue(script.contains("window.\(XRUserScripts.polyfillLoadedCallback)(false)"))
    }

    func test_messageHandlerNames_areTheLoaderAndTheBridge() {
        XCTAssertEqual(XRContentScript.messageHandlerNames, [XRContentScript.loadPolyfillMessage, "webxr"])
    }

    func test_layer_isBundledAndSpeaksProtocolV2() throws {
        let source = try XCTUnwrap(XRUserScripts.layerSource())

        XCTAssertTrue(source.contains("__webxrIOS"))
        XCTAssertFalse(source.contains("sourceMappingURL"))
        XCTAssertTrue(source.hasSuffix(";true;"))
    }
}
