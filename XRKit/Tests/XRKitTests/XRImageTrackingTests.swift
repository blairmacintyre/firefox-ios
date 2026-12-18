// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit
import UniformTypeIdentifiers
import XCTest
@testable import XRKit

@MainActor
final class XRImageTrackingTests: XCTestCase {
    private let feature = XRProtocolV2.imageTrackingFeature

    func testImageTracking_isAWorldSensingFeatureOfTheRearCamera() {
        XCTAssertTrue(XRProtocolV2.supportedFeatures.contains(feature))
        XCTAssertTrue(XRProtocolV2.worldTrackingFeatures.contains(feature))
        XCTAssertEqual(XRProtocolV2.requestedAuthorization(required: [], optional: [feature]), .worldSensing)
        XCTAssertFalse(XRProtocolV2.allows(XRSessionGrant(authorization: .minimal), feature))
        XCTAssertEqual(XRProtocolV2.conflictingFeature(in: [XRProtocolV2.faceTrackingFeature, feature]), feature)
    }

    func testReferenceImages_decodeEachEntryNamedByIndex() throws {
        let images = XRImageTracking.referenceImages(from: [
            ["image": try Self.pngBase64(), "widthInMeters": 0.2],
            ["image": try Self.pngBase64(), "widthInMeters": 0.05]
        ])

        XCTAssertEqual(images.count, 2)
        XCTAssertEqual(images[0]?.name, "0")
        XCTAssertEqual(images[1]?.name, "1")
        XCTAssertEqual(Double(images[0]?.physicalSize.width ?? 0), 0.2, accuracy: 1e-6)
        XCTAssertEqual(Double(images[1]?.physicalSize.width ?? 0), 0.05, accuracy: 1e-6)
    }

    func testReferenceImages_areNilForEntriesThatCantBeUsed() throws {
        let png = try Self.pngBase64()
        let images = XRImageTracking.referenceImages(from: [
            ["image": "not base64!", "widthInMeters": 0.1],
            ["image": Data("not an image".utf8).base64EncodedString(), "widthInMeters": 0.1],
            ["image": png, "widthInMeters": 0],
            ["image": png, "widthInMeters": -1],
            ["image": png],
            "not an object",
            ["image": png, "widthInMeters": 0.1]
        ])

        XCTAssertEqual(images.count, 7)
        XCTAssertTrue(images.prefix(6).allSatisfy { $0 == nil })
        XCTAssertEqual(images[6]?.name, "6")
    }

    func testReferenceImages_isEmptyWithoutAList() {
        XCTAssertTrue(XRImageTracking.referenceImages(from: nil).isEmpty)
        XCTAssertTrue(XRImageTracking.referenceImages(from: ["image": "x"]).isEmpty)
    }

    func testScores_markUndecodableImagesUntrackable() async {
        let scores = await XRImageTracking.scores(for: [nil, nil])
        XCTAssertEqual(scores, ["untrackable", "untrackable"])
    }

    func testDetectionImages_keepOnlyTrackableOnes() throws {
        let images = XRImageTracking.referenceImages(from: [
            ["image": try Self.pngBase64(), "widthInMeters": 0.1],
            ["image": "bad", "widthInMeters": 0.1],
            ["image": try Self.pngBase64(), "widthInMeters": 0.1]
        ])

        let detected = XRImageTracking.detectionImages(images, scores: ["untrackable", "untrackable", "trackable"])

        XCTAssertEqual(detected.compactMap(\.name), ["2"])
    }

    func testConfiguration_tracksUpToFourImagesWithScaleEstimation() throws {
        let entries = try (0..<6).map { ["image": try Self.pngBase64(cells: $0 + 2), "widthInMeters": 0.1] }
        let images = XRImageTracking.referenceImages(from: entries)
        let all = Set(images.compactMap { $0 })
        XCTAssertEqual(all.count, 6)
        try XCTSkipUnless(ARWorldTrackingConfiguration.isSupported, "ARKit configurations are stubs in the Simulator")

        let configuration = XRSessionController.makeWorldTrackingConfiguration(detectionImages: all)
        XCTAssertEqual(configuration.detectionImages.count, 6)
        XCTAssertEqual(configuration.maximumNumberOfTrackedImages, XRImageTracking.maximumTrackedImages)
        XCTAssertTrue(configuration.automaticImageScaleEstimationEnabled)

        let one = XRSessionController.makeWorldTrackingConfiguration(detectionImages: [try XCTUnwrap(images[0])])
        XCTAssertEqual(one.maximumNumberOfTrackedImages, 1)

        let none = XRSessionController.makeWorldTrackingConfiguration()
        XCTAssertTrue(none.detectionImages?.isEmpty ?? true)
        XCTAssertEqual(none.maximumNumberOfTrackedImages, 0)
    }

    func testPayload_isEmptyWithoutAnchors() {
        XCTAssertTrue(XRImageTracking.payload(for: []).isEmpty)
    }

    /// A small checkerboard PNG, base64 encoded as the JS layer sends it.
    private static func pngBase64(cells: Int = 8) throws -> String {
        let size = 64
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let cell = CGFloat(size) / CGFloat(cells)
        for row in 0..<cells {
            for column in 0..<cells {
                let shade: CGFloat = (row + column).isMultiple(of: 2) ? 0 : 1
                context.setFillColor(red: shade, green: shade, blue: shade, alpha: 1)
                context.fill(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell))
            }
        }
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return (data as Data).base64EncodedString()
    }
}
