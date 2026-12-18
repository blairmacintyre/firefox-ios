// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// A website imported from a .zip file, kept in its own folder and served by `XRLocalServer`.
struct XRLocalSite: Equatable, Sendable {
    let name: String
    let folder: URL
    let byteCount: Int64
}

enum XRLocalSiteError: Error, Equatable {
    case invalidName
    case notFound
    case alreadyExists
    case emptyArchive
}

/// The folders of imported sites, one per site, under a single root directory.
struct XRLocalSiteStore: Sendable {
    static let maxNameLength = 64
    private static let stagingPrefix = ".staging-"

    let root: URL

    static var defaultRoot: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("WebXRSites", isDirectory: true)
    }

    init(root: URL = XRLocalSiteStore.defaultRoot) {
        self.root = root
    }

    func sites() -> [XRLocalSite] {
        let fileManager = FileManager.default
        guard let names = try? fileManager.contentsOfDirectory(atPath: root.path) else { return [] }
        return names
            .filter { !$0.hasPrefix(".") }
            .compactMap { name in
                let folder = root.appendingPathComponent(name, isDirectory: true)
                var isDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue
                else { return nil }
                return XRLocalSite(name: name, folder: folder, byteCount: Self.byteCount(of: folder))
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func site(named name: String) -> XRLocalSite? {
        sites().first { $0.name == name }
    }

    /// Extracts `zip` into the site folder `name`, replacing a site of that name.
    /// An archive whose files all sit in one top-level folder is unwrapped, so the site starts at that folder.
    @discardableResult
    func importZip(at zip: URL, as name: String) throws -> XRLocalSite {
        guard Self.isValidName(name) else { throw XRLocalSiteError.invalidName }
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        let staging = root.appendingPathComponent(Self.stagingPrefix + UUID().uuidString, isDirectory: true)
        defer { try? fileManager.removeItem(at: staging) }

        try XRZipArchive(url: zip).extract(to: staging)
        let content = try Self.contentFolder(in: staging)

        let destination = root.appendingPathComponent(name, isDirectory: true)
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.moveItem(at: content, to: destination)
        return XRLocalSite(name: name, folder: destination, byteCount: Self.byteCount(of: destination))
    }

    func rename(_ name: String, to newName: String) throws {
        guard Self.isValidName(newName) else { throw XRLocalSiteError.invalidName }
        guard name != newName else { return }
        let source = root.appendingPathComponent(name, isDirectory: true)
        let destination = root.appendingPathComponent(newName, isDirectory: true)
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: source.path) else { throw XRLocalSiteError.notFound }
        guard !fileManager.fileExists(atPath: destination.path) else { throw XRLocalSiteError.alreadyExists }
        try fileManager.moveItem(at: source, to: destination)
    }

    func delete(_ name: String) throws {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        guard FileManager.default.fileExists(atPath: folder.path) else { throw XRLocalSiteError.notFound }
        try FileManager.default.removeItem(at: folder)
    }

    /// Removes leftovers from imports that were interrupted.
    func removeStaging() {
        let fileManager = FileManager.default
        let names = (try? fileManager.contentsOfDirectory(atPath: root.path)) ?? []
        for name in names where name.hasPrefix(Self.stagingPrefix) {
            try? fileManager.removeItem(at: root.appendingPathComponent(name))
        }
    }

    // MARK: Names

    /// Letters, digits, "-", "_" and ".", not starting with "." and at most `maxNameLength` long, so it works as a URL path.
    static func isValidName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= maxNameLength, !name.hasPrefix(".") else { return false }
        return name.unicodeScalars.allSatisfy(isAllowed)
    }

    /// A valid site name made from `text`, such as a zip file name; `nil` if nothing usable is left.
    static func suggestedName(from text: String) -> String? {
        var base = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.lowercased().hasSuffix(".zip") { base = String(base.dropLast(4)) }
        var scalars = String.UnicodeScalarView()
        for scalar in base.unicodeScalars {
            if isAllowed(scalar) {
                scalars.append(scalar)
            } else if scalar == " ", scalars.last != "-" {
                scalars.append("-")
            }
        }
        var name = String(scalars)
        while name.hasPrefix(".") || name.hasPrefix("-") { name.removeFirst() }
        name = String(name.prefix(maxNameLength))
        return isValidName(name) ? name : nil
    }

    /// A name based on `name` that no existing site uses, adding "-2", "-3" and so on.
    func uniqueName(from name: String) -> String {
        let taken = Set(sites().map(\.name))
        guard taken.contains(name) else { return name }
        var index = 2
        while true {
            let suffix = "-\(index)"
            let candidate = String(name.prefix(Self.maxNameLength - suffix.count)) + suffix
            if !taken.contains(candidate) { return candidate }
            index += 1
        }
    }

    private static func isAllowed(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "a"..."z", "A"..."Z", "0"..."9", "-", "_", ".": return true
        default: return false
        }
    }

    // MARK: Helpers

    private static func contentFolder(in staging: URL) throws -> URL {
        let fileManager = FileManager.default
        let items = try fileManager.contentsOfDirectory(atPath: staging.path).filter { !$0.hasPrefix(".") }
        guard !items.isEmpty else { throw XRLocalSiteError.emptyArchive }
        if items.count == 1 {
            let only = staging.appendingPathComponent(items[0], isDirectory: true)
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: only.path, isDirectory: &isDirectory), isDirectory.boolValue {
                return only
            }
        }
        return staging
    }

    private static func byteCount(of folder: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else {
            return 0
        }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? 0)
        }
        return total
    }
}
