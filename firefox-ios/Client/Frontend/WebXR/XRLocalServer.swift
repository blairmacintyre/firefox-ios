// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
@preconcurrency import GCDWebServers

/// Serves the imported local sites at `http://localhost:<port>/<site>/`, reachable only from this device.
/// GCDWebServer requires `start` and `stop` on the main thread; requests are answered on its own queues.
final class XRLocalServer: @unchecked Sendable {
    static let shared = XRLocalServer()

    static let mimeTypeOverrides = [
        "js": "text/javascript",
        "mjs": "text/javascript",
        "json": "application/json",
        "wasm": "application/wasm",
        "glb": "model/gltf-binary",
        "gltf": "model/gltf+json",
        "usdz": "model/vnd.usdz+zip",
        "hdr": "image/vnd.radiance",
        "ktx2": "image/ktx2",
        "webmanifest": "application/manifest+json",
    ]

    let store: XRLocalSiteStore
    let settings: XRSettings
    private var server: GCDWebServer?
    private(set) var lastError: Error?

    init(store: XRLocalSiteStore = XRLocalSiteStore(), settings: XRSettings = XRSettings()) {
        self.store = store
        self.settings = settings
    }

    @MainActor
    var isRunning: Bool { server?.isRunning ?? false }

    /// The port the server is listening on, or the configured port when it is stopped.
    @MainActor
    var port: Int {
        if let server, server.isRunning { return Int(server.port) }
        return settings.localServerPort
    }

    @MainActor
    var baseURL: URL {
        URL(string: "http://localhost:\(port)/")!
    }

    @MainActor
    func url(for site: XRLocalSite) -> URL {
        baseURL.appendingPathComponent(site.name, isDirectory: true)
    }

    /// Starts or stops the server to match the settings, restarting it if the port changed.
    @MainActor
    func applySettings() {
        guard settings.localServerEnabled else {
            stop()
            return
        }
        if let server, server.isRunning, Int(server.port) == settings.localServerPort { return }
        stop()
        try? start()
    }

    @MainActor
    func start(port: Int? = nil) throws {
        guard !isRunning else { return }
        store.removeStaging()
        try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        let server = GCDWebServer()
        server.addDefaultHandler(forMethod: "GET",
                                 request: GCDWebServerRequest.self,
                                 processBlock: Self.makeHandler(root: store.root))
        do {
            try server.start(options: [
                GCDWebServerOption_Port: port ?? settings.localServerPort,
                GCDWebServerOption_BindToLocalhost: true,
                GCDWebServerOption_AutomaticallySuspendInBackground: true,
            ])
            self.server = server
            lastError = nil
        } catch {
            lastError = error
            throw error
        }
    }

    @MainActor
    func stop() {
        server?.stop()
        server = nil
    }

    nonisolated private static func makeHandler(root: URL) -> GCDWebServerProcessBlock {
        return { @Sendable request in
            response(for: request.path, url: request.url, byteRange: request.byteRange, root: root)
        }
    }

    /// The response for a request path: a file, a folder's `index.html`, a folder listing, a redirect adding a
    /// trailing "/" to folders so relative links work, or 404.
    nonisolated static func response(for path: String, url: URL, byteRange: NSRange, root: URL) -> GCDWebServerResponse {
        let components = path.split(separator: "/").map(String.init)
        guard !components.contains(where: { $0 == ".." || $0.hasPrefix(".") }) else {
            return GCDWebServerResponse(statusCode: 404)
        }
        let target = components.reduce(root) { $0.appendingPathComponent($1) }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory) else {
            return GCDWebServerResponse(statusCode: 404)
        }

        let response: GCDWebServerResponse
        if isDirectory.boolValue {
            if !path.hasSuffix("/") {
                var redirect = URLComponents(url: url, resolvingAgainstBaseURL: false)
                redirect?.path = path + "/"
                return GCDWebServerResponse(redirect: redirect?.url ?? url, permanent: false)
            }
            let index = target.appendingPathComponent("index.html")
            if FileManager.default.fileExists(atPath: index.path), let file = fileResponse(index, byteRange: byteRange) {
                response = file
            } else {
                response = GCDWebServerDataResponse(html: listing(of: target, path: path))
                    ?? GCDWebServerResponse(statusCode: 500)
            }
        } else if let file = fileResponse(target, byteRange: byteRange) {
            response = file
        } else {
            return GCDWebServerResponse(statusCode: 404)
        }
        response.cacheControlMaxAge = 0
        response.setValue("*", forAdditionalHeader: "Access-Control-Allow-Origin")
        return response
    }

    nonisolated private static func fileResponse(_ file: URL, byteRange: NSRange) -> GCDWebServerResponse? {
        guard let response = GCDWebServerFileResponse(file: file.path,
                                                      byteRange: byteRange,
                                                      isAttachment: false,
                                                      mimeTypeOverrides: mimeTypeOverrides)
        else { return nil }
        response.setValue("bytes", forAdditionalHeader: "Accept-Ranges")
        return response
    }

    nonisolated private static func listing(of folder: URL, path: String) -> String {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let items = names.map { name -> String in
            var isDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path, isDirectory: &isDirectory)
            let display = escape(name) + (isDirectory.boolValue ? "/" : "")
            let href = (name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name)
                + (isDirectory.boolValue ? "/" : "")
            return "<li><a href=\"\(escape(href))\">\(display)</a></li>"
        }
        let title = escape(path)
        return """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(title)</title></head>
        <body style="font-family: -apple-system, sans-serif; font-size: 18px"><h1>\(title)</h1>
        <ul>\(items.joined(separator: "\n"))</ul></body></html>
        """
    }

    nonisolated private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
