// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit
import CoreImage

/// Encodes the camera image for `camera-access`: cropped and rotated to the viewport like the video behind the page,
/// stored bottom row first so it uploads to a WebGL texture the right way up, and compressed as JPEG.
final class XRCameraJPEGEncoder {
    /// The longest side of the encoded image, in pixels.
    static let maximumSide: CGFloat = 960
    static let quality: CGFloat = 0.7

    private let context = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// The encoded size for a viewport: its aspect ratio, at one pixel per point but no longer than `maximumSide`.
    static func outputSize(for viewport: CGSize) -> CGSize {
        let longest = max(viewport.width, viewport.height)
        guard longest > 0 else { return .zero }
        let scale = min(1, maximumSide / longest)
        return CGSize(width: max(1, (viewport.width * scale).rounded()), height: max(1, (viewport.height * scale).rounded()))
    }

    /// Maps camera image pixels (Core Image coordinates, origin bottom left) to output pixels, where the view's top
    /// edge lands at y = 0, the bottom of the image as Core Image draws it, which is the last row of the JPEG.
    /// `display` is ARKit's display transform, from normalized image to normalized view coordinates, both top left.
    static func transform(imageSize: CGSize, display: CGAffineTransform, outputSize: CGSize) -> CGAffineTransform {
        CGAffineTransform(scaleX: 1 / imageSize.width, y: 1 / imageSize.height)
            .concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 1))
            .concatenating(display)
            .concatenating(CGAffineTransform(scaleX: outputSize.width, y: outputSize.height))
    }

    /// The `camera` message for a frame, or nil if the image cannot be encoded.
    func payload(for frame: ARFrame, viewport: XRViewport) -> [String: Any]? {
        let size = Self.outputSize(for: viewport.size)
        guard size != .zero else { return nil }
        let image = CIImage(cvPixelBuffer: frame.capturedImage)
        let display = frame.displayTransform(for: viewport.orientation, viewportSize: viewport.size)
        let mapped = image
            .transformed(by: Self.transform(imageSize: image.extent.size, display: display, outputSize: size))
            .cropped(to: CGRect(origin: .zero, size: size))
        let options = [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: Self.quality]
        guard let jpeg = context.jpegRepresentation(of: mapped, colorSpace: colorSpace, options: options) else { return nil }
        return ["width": Int(size.width), "height": Int(size.height), "data": jpeg.base64EncodedString()]
    }
}
