// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest

@testable import Client

final class XRLocalSiteStoreTests: XCTestCase {
    private var directory: URL!
    private var store: XRLocalSiteStore!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("XRLocalSiteStoreTests-\(UUID().uuidString)")
        store = XRLocalSiteStore(root: directory.appendingPathComponent("sites"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        directory = nil
        store = nil
        try super.tearDownWithError()
    }

    private func makeZip(_ files: [(String, String)]) throws -> URL {
        var zip = XRTestZip()
        for (name, text) in files { zip.add(name, text) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(UUID().uuidString).zip")
        try zip.write(to: url)
        return url
    }

    func test_importZip_addsSite() throws {
        let zip = try makeZip([("index.html", "home"), ("js/app.js", "code")])

        let site = try store.importZip(at: zip, as: "demo")

        XCTAssertEqual(store.sites().map(\.name), ["demo"])
        XCTAssertGreaterThan(site.byteCount, 0)
        XCTAssertEqual(try String(contentsOf: site.folder.appendingPathComponent("js/app.js"), encoding: .utf8), "code")
    }

    func test_importZip_unwrapsSingleTopLevelFolder() throws {
        let zip = try makeZip([("my-site/index.html", "home"), ("my-site/a.js", "a")])

        let site = try store.importZip(at: zip, as: "demo")

        XCTAssertTrue(FileManager.default.fileExists(atPath: site.folder.appendingPathComponent("index.html").path))
    }

    func test_importZip_replacesExistingSite() throws {
        try store.importZip(at: makeZip([("old.html", "old")]), as: "demo")

        let site = try store.importZip(at: makeZip([("new.html", "new")]), as: "demo")

        XCTAssertEqual(store.sites().count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: site.folder.appendingPathComponent("old.html").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: site.folder.appendingPathComponent("new.html").path))
    }

    func test_importZip_rejectsEmptyArchiveAndBadName() throws {
        XCTAssertThrowsError(try store.importZip(at: makeZip([("__MACOSX/._x", "junk")]), as: "demo")) { error in
            XCTAssertEqual(error as? XRLocalSiteError, .emptyArchive)
        }
        XCTAssertThrowsError(try store.importZip(at: makeZip([("a.html", "a")]), as: "../up")) { error in
            XCTAssertEqual(error as? XRLocalSiteError, .invalidName)
        }
        XCTAssertTrue(store.sites().isEmpty)
    }

    func test_importZip_leavesNoStagingFolders() throws {
        try store.importZip(at: makeZip([("a/index.html", "a")]), as: "demo")
        _ = try? store.importZip(at: makeZip([]), as: "empty")

        let names = try FileManager.default.contentsOfDirectory(atPath: store.root.path)
        XCTAssertEqual(names, ["demo"])
    }

    func test_renameAndDelete() throws {
        try store.importZip(at: makeZip([("a.html", "a")]), as: "one")
        try store.importZip(at: makeZip([("b.html", "b")]), as: "two")

        try store.rename("one", to: "first")
        XCTAssertEqual(store.sites().map(\.name), ["first", "two"])

        XCTAssertThrowsError(try store.rename("first", to: "two")) { error in
            XCTAssertEqual(error as? XRLocalSiteError, .alreadyExists)
        }
        XCTAssertThrowsError(try store.rename("first", to: "bad name")) { error in
            XCTAssertEqual(error as? XRLocalSiteError, .invalidName)
        }

        try store.delete("two")
        XCTAssertEqual(store.sites().map(\.name), ["first"])
        XCTAssertThrowsError(try store.delete("two"))
    }

    func test_names() {
        XCTAssertTrue(XRLocalSiteStore.isValidName("hit-test_2.0"))
        XCTAssertFalse(XRLocalSiteStore.isValidName(""))
        XCTAssertFalse(XRLocalSiteStore.isValidName(".hidden"))
        XCTAssertFalse(XRLocalSiteStore.isValidName("a/b"))
        XCTAssertFalse(XRLocalSiteStore.isValidName("café"))
        XCTAssertFalse(XRLocalSiteStore.isValidName(String(repeating: "a", count: 65)))

        XCTAssertEqual(XRLocalSiteStore.suggestedName(from: "My Site (2).zip"), "My-Site-2")
        XCTAssertEqual(XRLocalSiteStore.suggestedName(from: ".hidden.ZIP"), "hidden")
        XCTAssertNil(XRLocalSiteStore.suggestedName(from: "???.zip"))
    }

    func test_uniqueName() throws {
        XCTAssertEqual(store.uniqueName(from: "demo"), "demo")
        try store.importZip(at: makeZip([("a.html", "a")]), as: "demo")
        try store.importZip(at: makeZip([("a.html", "a")]), as: "demo-2")
        XCTAssertEqual(store.uniqueName(from: "demo"), "demo-3")
    }
}

@MainActor
final class XRLocalServerTests: XCTestCase {
    private let suiteName = "XRLocalServerTests"
    private var directory: URL!
    private var defaults: UserDefaults!
    private var subject: XRLocalServer!

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("XRLocalServerTests-\(UUID().uuidString)")
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        let store = XRLocalSiteStore(root: directory.appendingPathComponent("sites"))
        subject = XRLocalServer(store: store, settings: XRSettings(defaults: defaults))

        var zip = XRTestZip()
        zip.add("index.html", "<h1>demo</h1>")
        zip.add("lib/module.wasm", "wasm")
        zip.add("lib/model.glb", "glb")
        zip.add("assets/readme.txt", "hello")
        let zipURL = directory.appendingPathComponent("demo.zip")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try zip.write(to: zipURL)
        try store.importZip(at: zipURL, as: "demo")
    }

    override func tearDown() async throws {
        subject.stop()
        subject = nil
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        try? FileManager.default.removeItem(at: directory)
        directory = nil
        try await super.tearDown()
    }

    private func get(_ path: String) async throws -> (String, HTTPURLResponse) {
        let url = URL(string: path, relativeTo: subject.baseURL)!
        let (data, response) = try await URLSession.shared.data(from: url)
        return (String(decoding: data, as: UTF8.self), try XCTUnwrap(response as? HTTPURLResponse))
    }

    func test_start_servesSiteIndexAndFiles() async throws {
        try subject.start(port: 0)
        XCTAssertTrue(subject.isRunning)
        XCTAssertNotEqual(subject.port, 0)

        let (index, indexResponse) = try await get("demo/")
        XCTAssertEqual(indexResponse.statusCode, 200)
        XCTAssertEqual(index, "<h1>demo</h1>")
        XCTAssertEqual(indexResponse.value(forHTTPHeaderField: "Access-Control-Allow-Origin"), "*")

        let (text, textResponse) = try await get("demo/assets/readme.txt")
        XCTAssertEqual(text, "hello")
        XCTAssertEqual(textResponse.mimeType, "text/plain")
    }

    func test_folderWithoutSlash_redirectsSoRelativeLinksWork() async throws {
        try subject.start(port: 0)
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        let (_, response) = try await session.data(from: URL(string: "demo", relativeTo: subject.baseURL)!)
        let http = try XCTUnwrap(response as? HTTPURLResponse)

        XCTAssertEqual(http.statusCode, 307)
        let location = try XCTUnwrap(http.value(forHTTPHeaderField: "Location"))
        XCTAssertTrue(location.hasSuffix("/demo/"), location)
    }

    func test_mimeTypes_forWebXRContent() async throws {
        try subject.start(port: 0)

        let (_, wasm) = try await get("demo/lib/module.wasm")
        let (_, glb) = try await get("demo/lib/model.glb")

        XCTAssertEqual(wasm.mimeType, "application/wasm")
        XCTAssertEqual(glb.mimeType, "model/gltf-binary")
    }

    func test_folderWithoutIndex_listsContents() async throws {
        try subject.start(port: 0)

        let (root, _) = try await get("/")
        let (lib, _) = try await get("demo/lib/")

        XCTAssertTrue(root.contains("href=\"demo/\""))
        XCTAssertTrue(lib.contains("module.wasm"))
    }

    func test_missingAndHiddenPaths_return404() async throws {
        try FileManager.default.createDirectory(at: subject.store.root.appendingPathComponent(".staging-x"),
                                                withIntermediateDirectories: true)
        try subject.start(port: 0)

        let (_, missing) = try await get("demo/nope.js")
        let (_, hidden) = try await get(".staging-x/")

        XCTAssertEqual(missing.statusCode, 404)
        XCTAssertEqual(hidden.statusCode, 404)
    }

    func test_stop() throws {
        try subject.start(port: 0)
        subject.stop()
        XCTAssertFalse(subject.isRunning)
    }

    func test_applySettings_followsEnabledSwitch() {
        subject.settings.localServerPort = Int.random(in: 20000...60000)

        subject.applySettings()
        XCTAssertFalse(subject.isRunning)

        subject.settings.localServerEnabled = true
        subject.applySettings()
        XCTAssertTrue(subject.isRunning)
        XCTAssertEqual(subject.port, subject.settings.localServerPort)
        XCTAssertEqual(subject.url(for: subject.store.sites()[0]).absoluteString,
                       "http://localhost:\(subject.port)/demo/")

        subject.settings.localServerEnabled = false
        subject.applySettings()
        XCTAssertFalse(subject.isRunning)
    }

    func test_settingsScreen_listsSitesAndMapsErrors() {
        DependencyHelperMock().bootstrapDependencies()
        defer { DependencyHelperMock().reset() }
        let controller = XRLocalServerSettingsViewController(windowUUID: .XCTestDefaultUUID, server: subject)

        let sections = controller.generateSettings()

        XCTAssertEqual(sections.count, 2)
        let toggle = try? XCTUnwrap(sections[0].children.first as? BoolSetting)
        XCTAssertEqual(toggle?.prefKey, XRSettings.localServerEnabledKey)
        let switchView = UISwitch()
        subject.settings.localServerEnabled = true
        let onToggle = controller.generateSettings()[0].children.first as? BoolSetting
        onToggle?.displayBool(switchView)
        XCTAssertTrue(switchView.isOn)
        XCTAssertEqual(sections[1].children.first?.title?.string, "demo")
        XCTAssertEqual(sections[1].children.count, 3)
        XCTAssertEqual(XRLocalServerSettingsViewController.message(for: XRLocalSiteError.invalidName),
                       XRStrings.serverInvalidName)
        XCTAssertEqual(XRLocalServerSettingsViewController.message(for: XRZipError.notAZip), XRStrings.serverBadZip)
        XCTAssertEqual(controller.serverStatus(), XRStrings.serverStopped)
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
