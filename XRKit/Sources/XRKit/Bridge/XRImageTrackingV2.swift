// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit
import ImageIO

/// The WebXR `image-tracking` feature: reference images from the page's `trackedImages`, their trackability scores,
/// and the image anchors ARKit reports each frame.
enum XRImageTracking {
    /// The most images ARKit follows continuously; others are detected but not tracked once out of view.
    static let maximumTrackedImages = 4

    /// One reference image per entry of `trackedImages`, named by its index; `nil` where an entry can't be decoded.
    static func referenceImages(from value: Any?) -> [ARReferenceImage?] {
        guard let entries = value as? [Any] else { return [] }
        return entries.enumerated().map { index, entry in
            guard let fields = entry as? [String: Any],
                  let base64 = fields["image"] as? String,
                  let width = (fields["widthInMeters"] as? NSNumber)?.doubleValue, width > 0, width.isFinite,
                  let data = Data(base64Encoded: base64),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { return nil }
            let reference = ARReferenceImage(image, orientation: .up, physicalWidth: CGFloat(width))
            reference.name = String(index)
            return reference
        }
    }

    /// Whether ARKit can track each image: "trackable", or "untrackable" when it can't be decoded or lacks features.
    static func scores(for images: [ARReferenceImage?]) async -> [String] {
        var scores: [String] = []
        for image in images {
            guard let image else {
                scores.append("untrackable")
                continue
            }
            let error: Error? = await withCheckedContinuation { continuation in
                image.validate { continuation.resume(returning: $0) }
            }
            scores.append(error == nil ? "trackable" : "untrackable")
        }
        return scores
    }

    /// The images ARKit should look for: those that scored "trackable".
    static func detectionImages(_ images: [ARReferenceImage?], scores: [String]) -> Set<ARReferenceImage> {
        Set(zip(images, scores).compactMap { image, score in score == "trackable" ? image : nil })
    }

    /// Each image anchor as `index`, `transform`, `tracked` and `measuredWidth`, for the frame message.
    static func payload(for anchors: [ARImageAnchor]) -> [[String: Any]] {
        anchors.compactMap { anchor in
            guard let name = anchor.referenceImage.name, let index = Int(name) else { return nil }
            return [
                "index": index,
                "transform": anchor.transform.columnMajorArray,
                "tracked": anchor.isTracked,
                "measuredWidth": Double(anchor.referenceImage.physicalSize.width * anchor.estimatedScaleFactor)
            ]
        }
        .sorted { ($0["index"] as? Int ?? 0) < ($1["index"] as? Int ?? 0) }
    }
}
