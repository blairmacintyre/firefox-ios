// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest

@testable import Client

@MainActor
final class XRSettingsTests: XCTestCase {
    private let suiteName = "XRSettingsTests"
    private var defaults: UserDefaults!
    private var subject: XRSettings!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        subject = XRSettings(defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        subject = nil
        super.tearDown()
    }

    // MARK: - Layer URL

    func test_layerURL_defaultsToBundled() {
        XCTAssertNil(subject.layerURL)
    }

    func test_layerURL_acceptsHTTPAndHTTPS() {
        XCTAssertEqual(XRSettings.layerURL(from: " http://192.168.4.39:8000/dist/webxr-ios.js ")?.host, "192.168.4.39")
        XCTAssertNotNil(XRSettings.layerURL(from: "https://example.com/webxr.js"))
    }

    func test_layerURL_rejectsOtherText() {
        XCTAssertNil(XRSettings.layerURL(from: ""))
        XCTAssertNil(XRSettings.layerURL(from: "file:///webxr.js"))
        XCTAssertNil(XRSettings.layerURL(from: "javascript:alert(1)"))
        XCTAssertNil(XRSettings.layerURL(from: "not a url"))
    }

    func test_layerURL_savesAndClears() {
        subject.layerURL = URL(string: "https://example.com/webxr.js")
        XCTAssertEqual(XRSettings(defaults: defaults).layerURL?.absoluteString, "https://example.com/webxr.js")

        subject.layerURL = nil
        XCTAssertNil(defaults.string(forKey: XRSettings.layerURLKey))
    }

    func test_layerURLPersister_validatesAndSaves() {
        let persister = XRLayerURLPersister(settings: subject)

        XCTAssertTrue(XRLayerURLPersister.isValid(""))
        XCTAssertTrue(XRLayerURLPersister.isValid("https://example.com/webxr.js"))
        XCTAssertFalse(XRLayerURLPersister.isValid("example"))

        persister.writePersistedValue(value: "https://example.com/webxr.js")
        XCTAssertEqual(persister.readPersistedValue(), "https://example.com/webxr.js")
        persister.writePersistedValue(value: "")
        XCTAssertNil(persister.readPersistedValue())
    }

    // MARK: - Video delay

    func test_videoDelay_defaultAndClamped() {
        XCTAssertEqual(subject.videoDelayFrames, XRSettings.defaultVideoDelayFrames)

        subject.videoDelayFrames = 3
        XCTAssertEqual(XRSettings(defaults: defaults).videoDelayFrames, 3)

        defaults.set(9, forKey: XRSettings.videoDelayFramesKey)
        XCTAssertEqual(subject.videoDelayFrames, XRSettings.videoDelayChoices.upperBound)
    }

    // MARK: - Local server

    func test_localServer_defaultsOffOnPort8080() {
        XCTAssertFalse(subject.localServerEnabled)
        XCTAssertEqual(subject.localServerPort, 8080)
    }

    func test_localServerPort_savesAndIgnoresOutOfRange() {
        subject.localServerPort = 9000
        XCTAssertEqual(XRSettings(defaults: defaults).localServerPort, 9000)

        defaults.set(80, forKey: XRSettings.localServerPortKey)
        XCTAssertEqual(subject.localServerPort, 8080)
    }

    func test_localServerPort_fromText() {
        XCTAssertEqual(XRSettings.localServerPort(from: " 8081 "), 8081)
        XCTAssertNil(XRSettings.localServerPort(from: "80"))
        XCTAssertNil(XRSettings.localServerPort(from: "70000"))
        XCTAssertNil(XRSettings.localServerPort(from: "port"))
    }

    func test_localServerPortPersister_validatesSavesAndNotifies() {
        var changes = 0
        let persister = XRLocalServerPortPersister(settings: subject) { changes += 1 }

        XCTAssertTrue(XRLocalServerPortPersister.isValid(""))
        XCTAssertTrue(XRLocalServerPortPersister.isValid("9000"))
        XCTAssertFalse(XRLocalServerPortPersister.isValid("22"))

        persister.writePersistedValue(value: "9000")
        persister.writePersistedValue(value: "9000")
        XCTAssertEqual(persister.readPersistedValue(), "9000")
        XCTAssertEqual(changes, 1)

        persister.writePersistedValue(value: "")
        XCTAssertEqual(subject.localServerPort, 8080)
        XCTAssertEqual(changes, 2)
    }

    func test_videoDelayTitles() {
        XCTAssertEqual(XRSettingsViewController.videoDelayTitle(0), XRStrings.settingsVideoDelayNone)
        XCTAssertEqual(XRSettingsViewController.videoDelayTitle(1), XRStrings.settingsVideoDelayOne)
        XCTAssertEqual(
            XRSettingsViewController.videoDelayTitle(3),
            String(format: XRStrings.settingsVideoDelayFrames, 3)
        )
    }

    // MARK: - Layer loading

    func test_layerSource_withoutURL_usesBundledCopy() async {
        let result = await XRUserScripts.layerSource(settings: subject) { _ in
            XCTFail("Nothing should be fetched")
            return ""
        }

        XCTAssertEqual(result.source, XRUserScripts.layerSource())
        XCTAssertNil(result.notice)
    }

    func test_layerSource_withURL_usesFetchedCopy() async {
        subject.layerURL = URL(string: "http://192.168.4.39:8000/dist/webxr-ios.js")

        let result = await XRUserScripts.layerSource(settings: subject) { url in
            XCTAssertEqual(url.absoluteString, "http://192.168.4.39:8000/dist/webxr-ios.js")
            return "window.fetched = 1;"
        }

        XCTAssertEqual(result.source, "window.fetched = 1;\n;true;")
        XCTAssertTrue(result.notice?.hasPrefix("console.info(") ?? false)
    }

    func test_layerSource_whenFetchFails_fallsBackToBundledCopyAndWarns() async {
        subject.layerURL = URL(string: "http://192.168.4.39:8000/dist/webxr-ios.js")

        let result = await XRUserScripts.layerSource(settings: subject) { _ in
            throw URLError(.cannotConnectToHost)
        }

        XCTAssertEqual(result.source, XRUserScripts.layerSource())
        XCTAssertTrue(result.notice?.hasPrefix("console.warn(") ?? false)
    }

    func test_consoleScript_escapesMessage() {
        XCTAssertEqual(XRUserScripts.consoleScript("warn", "a \"b\"\n"), #"console.warn(...["a \"b\"\n"]);"#)
    }
}
