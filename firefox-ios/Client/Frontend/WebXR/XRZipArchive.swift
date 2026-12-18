// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Compression
import Foundation

enum XRZipError: Error, Equatable {
    case notAZip
    case corrupt(String)
    case unsupported(String)
    case unsafePath(String)
    case checksumMismatch(String)
}

/// Reads a .zip file and extracts its stored and deflated entries, including Zip64 archives.
struct XRZipArchive {
    struct Entry: Equatable {
        /// The entry's path inside the archive, with "/" separators and no "." or empty components.
        let path: String
        let isDirectory: Bool
        let method: UInt16
        let flags: UInt16
        let crc32: UInt32
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    private static let stored: UInt16 = 0
    private static let deflated: UInt16 = 8
    private static let chunkSize = 64 * 1024

    let entries: [Entry]
    private let data: Data

    init(url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .alwaysMapped))
    }

    init(data: Data) throws {
        self.data = data.startIndex == 0 ? data : Data(data)
        entries = try Self.readEntries(self.data)
    }

    /// Writes every entry under `directory`, skipping macOS metadata (`__MACOSX/`, `.DS_Store`).
    func extract(to directory: URL) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        for entry in entries where !Self.isMetadata(entry.path) {
            let destination = directory.appendingPathComponent(entry.path, isDirectory: entry.isDirectory)
            if entry.isDirectory {
                try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
                continue
            }
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
            try write(entry, to: destination)
        }
    }

    static func isMetadata(_ path: String) -> Bool {
        let components = path.split(separator: "/")
        return components.first == "__MACOSX" || components.last == ".DS_Store"
    }

    private func write(_ entry: Entry, to destination: URL) throws {
        guard entry.flags & 1 == 0 else { throw XRZipError.unsupported("encrypted entry \(entry.path)") }
        let start = try dataOffset(of: entry)
        guard start + entry.compressedSize <= data.count else { throw XRZipError.corrupt("truncated \(entry.path)") }
        let compressed = data.subdata(in: start..<(start + entry.compressedSize))

        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }
        let sink = Sink(handle: handle, limit: entry.uncompressedSize)

        switch entry.method {
        case Self.stored:
            try sink.write(compressed)
        case Self.deflated:
            let filter = try OutputFilter(.decompress, using: .zlib) { chunk in
                if let chunk { try sink.write(chunk) }
            }
            var offset = 0
            while offset < compressed.count {
                let end = min(offset + Self.chunkSize, compressed.count)
                try filter.write(compressed.subdata(in: offset..<end))
                offset = end
            }
            try filter.finalize()
        default:
            throw XRZipError.unsupported("compression method \(entry.method) for \(entry.path)")
        }

        guard sink.count == entry.uncompressedSize else { throw XRZipError.corrupt("wrong size for \(entry.path)") }
        guard sink.crc.value == entry.crc32 else { throw XRZipError.checksumMismatch(entry.path) }
    }

    private func dataOffset(of entry: Entry) throws -> Int {
        let header = entry.localHeaderOffset
        guard try Self.u32(data, header) == 0x04034b50 else { throw XRZipError.corrupt("bad local header") }
        let nameLength = Int(try Self.u16(data, header + 26))
        let extraLength = Int(try Self.u16(data, header + 28))
        return header + 30 + nameLength + extraLength
    }

    // MARK: Central directory

    private static func readEntries(_ data: Data) throws -> [Entry] {
        let end = try endOfCentralDirectory(data)
        var count = Int(try u16(data, end + 10))
        var offset = Int(try u32(data, end + 16))

        if count == 0xFFFF || offset == 0xFFFF_FFFF, end >= 20, try u32(data, end - 20) == 0x07064b50 {
            let record = try int64(data, end - 12)
            guard try u32(data, record) == 0x06064b50 else { throw XRZipError.corrupt("bad Zip64 record") }
            count = try int64(data, record + 32)
            offset = try int64(data, record + 48)
        }

        var entries: [Entry] = []
        entries.reserveCapacity(min(count, 100_000))
        for _ in 0..<count {
            guard try u32(data, offset) == 0x02014b50 else { throw XRZipError.corrupt("bad central directory") }
            let flags = try u16(data, offset + 8)
            let method = try u16(data, offset + 10)
            let crc = try u32(data, offset + 16)
            var compressed = Int(try u32(data, offset + 20))
            var uncompressed = Int(try u32(data, offset + 24))
            let nameLength = Int(try u16(data, offset + 28))
            let extraLength = Int(try u16(data, offset + 30))
            let commentLength = Int(try u16(data, offset + 32))
            var localOffset = Int(try u32(data, offset + 42))

            let nameStart = offset + 46
            let rawName = try bytes(data, nameStart, nameLength)
            let name = (flags & 0x800 != 0 ? String(data: rawName, encoding: .utf8) : nil)
                ?? String(data: rawName, encoding: .utf8)
                ?? String(data: rawName, encoding: .windowsCP1252)
                ?? ""

            let extra = try bytes(data, nameStart + nameLength, extraLength)
            try applyZip64(extra, uncompressed: &uncompressed, compressed: &compressed, offset: &localOffset)

            let isDirectory = name.hasSuffix("/") || name.hasSuffix("\\")
            if let path = try safePath(name) {
                entries.append(Entry(path: path,
                                     isDirectory: isDirectory,
                                     method: method,
                                     flags: flags,
                                     crc32: crc,
                                     compressedSize: compressed,
                                     uncompressedSize: uncompressed,
                                     localHeaderOffset: localOffset))
            }
            offset = nameStart + nameLength + extraLength + commentLength
        }
        return entries
    }

    private static func endOfCentralDirectory(_ data: Data) throws -> Int {
        guard data.count >= 22 else { throw XRZipError.notAZip }
        let lowest = max(0, data.count - 22 - 0xFFFF)
        var position = data.count - 22
        while position >= lowest {
            if try u32(data, position) == 0x06054b50 { return position }
            position -= 1
        }
        throw XRZipError.notAZip
    }

    /// Replaces the 32-bit sizes and offset that are 0xFFFFFFFF with the values in the Zip64 extra field.
    private static func applyZip64(_ extra: Data, uncompressed: inout Int, compressed: inout Int, offset: inout Int) throws {
        var position = 0
        while position + 4 <= extra.count {
            let id = try u16(extra, position)
            let size = Int(try u16(extra, position + 2))
            if id == 0x0001 {
                var field = position + 4
                if uncompressed == 0xFFFF_FFFF { uncompressed = try int64(extra, field); field += 8 }
                if compressed == 0xFFFF_FFFF { compressed = try int64(extra, field); field += 8 }
                if offset == 0xFFFF_FFFF { offset = try int64(extra, field) }
                return
            }
            position += 4 + size
        }
    }

    /// The entry name as a relative path; `nil` for the archive root, and an error for names that leave it.
    static func safePath(_ name: String) throws -> String? {
        let normalized = name.replacingOccurrences(of: "\\", with: "/")
        if normalized.hasPrefix("/") || normalized.dropFirst().hasPrefix(":") {
            throw XRZipError.unsafePath(name)
        }
        var components: [Substring] = []
        for component in normalized.split(separator: "/", omittingEmptySubsequences: true) {
            if component == "." { continue }
            if component == ".." { throw XRZipError.unsafePath(name) }
            components.append(component)
        }
        return components.isEmpty ? nil : components.joined(separator: "/")
    }

    // MARK: Little-endian reads

    private static func bytes(_ data: Data, _ offset: Int, _ count: Int) throws -> Data {
        guard offset >= 0, count >= 0, offset + count <= data.count else { throw XRZipError.corrupt("out of bounds") }
        return data.subdata(in: offset..<(offset + count))
    }

    private static func u16(_ data: Data, _ offset: Int) throws -> UInt16 {
        guard offset >= 0, offset + 2 <= data.count else { throw XRZipError.corrupt("out of bounds") }
        return data.withUnsafeBytes { UInt16(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt16.self)) }
    }

    private static func u32(_ data: Data, _ offset: Int) throws -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { throw XRZipError.corrupt("out of bounds") }
        return data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
    }

    private static func int64(_ data: Data, _ offset: Int) throws -> Int {
        guard offset >= 0, offset + 8 <= data.count else { throw XRZipError.corrupt("out of bounds") }
        let value = data.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self)) }
        guard value <= UInt64(Int.max) else { throw XRZipError.corrupt("size too large") }
        return Int(value)
    }

    /// Writes an entry's bytes, refusing more than the archive declared and keeping a running CRC-32.
    private final class Sink {
        let handle: FileHandle
        let limit: Int
        var count = 0
        var crc = XRCRC32()

        init(handle: FileHandle, limit: Int) {
            self.handle = handle
            self.limit = limit
        }

        func write(_ chunk: Data) throws {
            count += chunk.count
            guard count <= limit else { throw XRZipError.corrupt("entry larger than declared") }
            crc.update(chunk)
            try handle.write(contentsOf: chunk)
        }
    }
}

struct XRCRC32 {
    private static let table: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = value & 1 == 1 ? 0xEDB88320 ^ (value >> 1) : value >> 1
        }
        return value
    }

    private var state: UInt32 = 0xFFFF_FFFF

    var value: UInt32 { state ^ 0xFFFF_FFFF }

    mutating func update(_ data: Data) {
        var crc = state
        data.withUnsafeBytes { buffer in
            for byte in buffer {
                crc = Self.table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
            }
        }
        state = crc
    }
}
