// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest

@testable import Client

/// Builds small .zip files for tests.
struct XRTestZip {
    struct File {
        let name: String
        let contents: Data
        var deflate = true
        var flags: UInt16 = 0
        var badCRC = false
    }

    var files: [File] = []
    var zip64 = false

    mutating func add(_ name: String, _ text: String, deflate: Bool = true) {
        files.append(File(name: name, contents: Data(text.utf8), deflate: deflate))
    }

    func data() throws -> Data {
        var body = Data()
        var central = Data()
        for file in files {
            var crc = XRCRC32()
            crc.update(file.contents)
            let checksum = file.badCRC ? crc.value ^ 1 : crc.value
            let isDirectory = file.name.hasSuffix("/")
            let useDeflate = file.deflate && !isDirectory
            let payload = useDeflate ? try (file.contents as NSData).compressed(using: .zlib) as Data : file.contents
            let method: UInt16 = useDeflate ? 8 : 0
            let name = Data(file.name.utf8)
            let offset = body.count

            body.append(le32(0x04034b50))
            body.append(le16(20)); body.append(le16(file.flags | 0x800)); body.append(le16(method))
            body.append(le16(0)); body.append(le16(0))
            body.append(le32(checksum))
            body.append(le32(UInt32(payload.count)))
            body.append(le32(UInt32(file.contents.count)))
            body.append(le16(UInt16(name.count))); body.append(le16(0))
            body.append(name)
            body.append(payload)

            var extra = Data()
            if zip64 {
                extra.append(le16(0x0001)); extra.append(le16(24))
                extra.append(le64(UInt64(file.contents.count)))
                extra.append(le64(UInt64(payload.count)))
                extra.append(le64(UInt64(offset)))
            }
            central.append(le32(0x02014b50))
            central.append(le16(45)); central.append(le16(45))
            central.append(le16(file.flags | 0x800)); central.append(le16(method))
            central.append(le16(0)); central.append(le16(0))
            central.append(le32(checksum))
            central.append(le32(zip64 ? 0xFFFF_FFFF : UInt32(payload.count)))
            central.append(le32(zip64 ? 0xFFFF_FFFF : UInt32(file.contents.count)))
            central.append(le16(UInt16(name.count))); central.append(le16(UInt16(extra.count))); central.append(le16(0))
            central.append(le16(0)); central.append(le16(0)); central.append(le32(0))
            central.append(le32(zip64 ? 0xFFFF_FFFF : UInt32(offset)))
            central.append(name)
            central.append(extra)
        }

        var zip = body
        let centralOffset = zip.count
        zip.append(central)
        if zip64 {
            let recordOffset = zip.count
            zip.append(le32(0x06064b50)); zip.append(le64(44)); zip.append(le16(45)); zip.append(le16(45))
            zip.append(le32(0)); zip.append(le32(0))
            zip.append(le64(UInt64(files.count))); zip.append(le64(UInt64(files.count)))
            zip.append(le64(UInt64(central.count))); zip.append(le64(UInt64(centralOffset)))
            zip.append(le32(0x07064b50)); zip.append(le32(0)); zip.append(le64(UInt64(recordOffset))); zip.append(le32(1))
        }
        zip.append(le32(0x06054b50)); zip.append(le16(0)); zip.append(le16(0))
        zip.append(le16(zip64 ? 0xFFFF : UInt16(files.count))); zip.append(le16(zip64 ? 0xFFFF : UInt16(files.count)))
        zip.append(le32(UInt32(central.count))); zip.append(le32(zip64 ? 0xFFFF_FFFF : UInt32(centralOffset)))
        zip.append(le16(0))
        return zip
    }

    func write(to url: URL) throws {
        try data().write(to: url)
    }

    private func le16(_ value: UInt16) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    private func le32(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    private func le64(_ value: UInt64) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
}

final class XRZipArchiveTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("XRZipArchiveTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        directory = nil
        try super.tearDownWithError()
    }

    func test_extract_writesStoredAndDeflatedFiles() throws {
        var zip = XRTestZip()
        zip.add("index.html", "<h1>Hello</h1>", deflate: false)
        zip.add("js/", "")
        zip.add("js/app.js", String(repeating: "console.log('xr');\n", count: 500))

        try XRZipArchive(data: zip.data()).extract(to: directory)

        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent("index.html"), encoding: .utf8),
                       "<h1>Hello</h1>")
        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent("js/app.js"), encoding: .utf8),
                       String(repeating: "console.log('xr');\n", count: 500))
    }

    func test_extract_readsZip64() throws {
        var zip = XRTestZip(zip64: true)
        zip.add("a.txt", "first")
        zip.add("b/c.txt", "second", deflate: false)

        let archive = try XRZipArchive(data: zip.data())
        try archive.extract(to: directory)

        XCTAssertEqual(archive.entries.map(\.path), ["a.txt", "b/c.txt"])
        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent("b/c.txt"), encoding: .utf8), "second")
    }

    func test_extract_skipsMacOSMetadata() throws {
        var zip = XRTestZip()
        zip.add("site/index.html", "page")
        zip.add("__MACOSX/site/._index.html", "junk")
        zip.add("site/.DS_Store", "junk")

        try XRZipArchive(data: zip.data()).extract(to: directory)

        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("site/index.html").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("__MACOSX").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("site/.DS_Store").path))
    }

    func test_init_rejectsPathsOutsideTheArchive() throws {
        for name in ["../evil.js", "a/../../evil.js", "/etc/evil", "C:\\evil.js", "a\\..\\..\\evil"] {
            var zip = XRTestZip()
            zip.add(name, "x")
            XCTAssertThrowsError(try XRZipArchive(data: zip.data()), name) { error in
                XCTAssertEqual(error as? XRZipError, .unsafePath(name))
            }
        }
    }

    func test_safePath_normalizes() throws {
        XCTAssertEqual(try XRZipArchive.safePath("a/./b//c.txt"), "a/b/c.txt")
        XCTAssertEqual(try XRZipArchive.safePath("dir\\file.txt"), "dir/file.txt")
        XCTAssertNil(try XRZipArchive.safePath("./"))
    }

    func test_extract_detectsChecksumMismatch() throws {
        var zip = XRTestZip()
        zip.files.append(.init(name: "bad.txt", contents: Data("contents".utf8), badCRC: true))

        XCTAssertThrowsError(try XRZipArchive(data: zip.data()).extract(to: directory)) { error in
            XCTAssertEqual(error as? XRZipError, .checksumMismatch("bad.txt"))
        }
    }

    func test_extract_rejectsEncryptedEntries() throws {
        var zip = XRTestZip()
        zip.files.append(.init(name: "secret.txt", contents: Data("x".utf8), flags: 1))

        XCTAssertThrowsError(try XRZipArchive(data: zip.data()).extract(to: directory)) { error in
            XCTAssertEqual(error as? XRZipError, .unsupported("encrypted entry secret.txt"))
        }
    }

    func test_init_rejectsOtherFiles() {
        XCTAssertThrowsError(try XRZipArchive(data: Data("not a zip file at all, just some text".utf8))) { error in
            XCTAssertEqual(error as? XRZipError, .notAZip)
        }
        XCTAssertThrowsError(try XRZipArchive(data: Data()))
    }

    func test_crc32_matchesKnownValue() {
        var crc = XRCRC32()
        crc.update(Data("123456789".utf8))
        XCTAssertEqual(crc.value, 0xCBF43926)
    }
}
