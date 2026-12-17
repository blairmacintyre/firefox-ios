// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Accelerate
import ARKit

/// Downscales ARKit's bi-planar YCbCr camera image and base64-encodes both planes for the v1
/// `onComputerVisionData` event. Buffers are allocated once and reused for every frame.
final class XRCameraImageEncoder {
    struct EncodedImage {
        let lumaSize: CGSize
        let luma: String
        let chromaSize: CGSize
        let chroma: String
        /// How much the image was shrunk; camera intrinsics are divided by this.
        let scaleFactor: Float
    }

    private var lumaBuffer = vImage_Buffer()
    private var chromaBuffer = vImage_Buffer()
    private var lumaData = Data()
    private var chromaData = Data()
    private var lumaSize = CGSize.zero
    private var scaleFactor: Float = 1

    deinit {
        free(lumaBuffer.data)
        free(chromaBuffer.data)
    }

    /// Halves `size` until its longest side is under 512, stopping early rather than produce an odd side.
    static func downscaledSize(for size: CGSize) -> (size: CGSize, scaleFactor: Float) {
        var result = size
        var factor: Float = 1
        while Int(result.width) % 2 == 0, Int(result.height) % 2 == 0, max(result.width, result.height) >= 512 {
            result = CGSize(width: result.width / 2, height: result.height / 2)
            factor *= 2
        }
        return (result, factor)
    }

    func encode(_ pixelBuffer: CVPixelBuffer) -> EncodedImage? {
        guard CVPixelBufferGetPlaneCount(pixelBuffer) == 2 else { return nil }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        if lumaSize == .zero {
            let fullSize = CGSize(width: CVPixelBufferGetWidthOfPlane(pixelBuffer, 0),
                                  height: CVPixelBufferGetHeightOfPlane(pixelBuffer, 0))
            (lumaSize, scaleFactor) = Self.downscaledSize(for: fullSize)
        }
        let chromaSize = CGSize(width: lumaSize.width / 2, height: lumaSize.height / 2)

        guard prepare(&lumaBuffer, size: lumaSize, bytesPerPixel: 1),
              prepare(&chromaBuffer, size: chromaSize, bytesPerPixel: 2)
        else { return nil }

        var lumaSource = sourceBuffer(pixelBuffer, plane: 0)
        var chromaSource = sourceBuffer(pixelBuffer, plane: 1)
        guard vImageScale_Planar8(&lumaSource, &lumaBuffer, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError,
              vImageScale_CbCr8(&chromaSource, &chromaBuffer, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError
        else { return nil }

        copyRows(of: lumaBuffer, bytesPerPixel: 1, into: &lumaData)
        copyRows(of: chromaBuffer, bytesPerPixel: 2, into: &chromaData)
        return EncodedImage(lumaSize: lumaSize,
                            luma: lumaData.base64EncodedString(),
                            chromaSize: chromaSize,
                            chroma: chromaData.base64EncodedString(),
                            scaleFactor: scaleFactor)
    }

    private func prepare(_ buffer: inout vImage_Buffer, size: CGSize, bytesPerPixel: Int) -> Bool {
        guard buffer.data == nil else { return true }
        let error = vImageBuffer_Init(
            &buffer,
            vImagePixelCount(size.height),
            vImagePixelCount(size.width),
            UInt32(8 * bytesPerPixel),
            vImage_Flags(kvImageNoFlags)
        )
        return error == kvImageNoError
    }

    private func sourceBuffer(_ pixelBuffer: CVPixelBuffer, plane: Int) -> vImage_Buffer {
        vImage_Buffer(data: CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, plane),
                      height: vImagePixelCount(CVPixelBufferGetHeightOfPlane(pixelBuffer, plane)),
                      width: vImagePixelCount(CVPixelBufferGetWidthOfPlane(pixelBuffer, plane)),
                      rowBytes: CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, plane))
    }

    /// Packs rows tightly (vImage rows may be padded) into a reusable `Data`.
    private func copyRows(of buffer: vImage_Buffer, bytesPerPixel: Int, into data: inout Data) {
        let rowLength = Int(buffer.width) * bytesPerPixel
        let height = Int(buffer.height)
        if data.count != rowLength * height {
            data = Data(count: rowLength * height)
        }
        guard let source = buffer.data else { return }
        data.withUnsafeMutableBytes { destination in
            guard let base = destination.baseAddress else { return }
            for row in 0..<height {
                memcpy(base + row * rowLength, source + row * buffer.rowBytes, rowLength)
            }
        }
    }
}
