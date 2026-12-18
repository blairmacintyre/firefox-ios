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

    func test_polyfill_isBundledWithPatches() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "WebXRPolyfill", withExtension: "js"))
        let source = try String(contentsOf: url, encoding: .utf8)

        XCTAssertTrue(source.contains("const isWebXRViewer = true;"))
        XCTAssertTrue(source.contains("onUpdate.postMessage({ timestamp: this._rawARData"))
    }

    func test_polyfillLoadedScript_callsStubCallback() {
        let script = XRUserScripts.polyfillLoadedScript(succeeded: false)

        XCTAssertTrue(script.contains("window.\(XRUserScripts.polyfillLoadedCallback)(false)"))
    }

    func test_messageHandlerNames_coverEveryBridgeMessage() {
        let names = Set(XRContentScript.messageHandlerNames)

        XCTAssertTrue(names.contains(XRContentScript.loadPolyfillMessage))
        for message in XRBridgeMessage.allCases {
            XCTAssertTrue(names.contains(message.rawValue), message.rawValue)
        }
        XCTAssertTrue(names.contains("webxr"))
    }

    func test_currentLayer_isBundledAndSpeaksProtocolV2() throws {
        let source = try XCTUnwrap(XRUserScripts.source(for: .current))

        XCTAssertTrue(source.contains("__webxrIOS"))
        XCTAssertFalse(source.contains("sourceMappingURL"))
        XCTAssertTrue(source.hasSuffix(";true;"))
    }

    func test_selectedLayer_defaultsToCurrentAndHonorsLegacySwitch() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "XRUserScriptsTests"))
        defaults.removePersistentDomain(forName: "XRUserScriptsTests")
        XCTAssertEqual(XRUserScripts.selectedLayer(defaults: defaults), .current)

        defaults.set("legacy", forKey: XRUserScripts.layerDefaultsKey)
        XCTAssertEqual(XRUserScripts.selectedLayer(defaults: defaults), .legacy)
        defaults.removePersistentDomain(forName: "XRUserScriptsTests")
    }
}
