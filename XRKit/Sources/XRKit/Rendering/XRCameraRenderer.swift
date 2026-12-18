// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit
import MetalKit

/// Draws the camera image behind the (transparent) web view, plus optional plane outlines for debugging.
///
/// Each display refresh it hands any new ARKit frame to `onNewFrame` (when `XRFrameSync` allows) and draws
/// the frame the page has caught up with.
@MainActor
final class XRCameraRenderer: NSObject {
    let view: MTKView
    /// Called with each camera frame that should be sent to the page.
    var onNewFrame: ((ARFrame, XRViewport) -> Void)?
    var showsPlanes = false
    /// Display refreshes to hold a camera image after the page draws its frame, to match WebKit's compositing delay.
    var videoDelayFrames = 0 {
        didSet { frameSync.displayDelay = Double(videoDelayFrames) / Double(max(view.preferredFramesPerSecond, 1)) }
    }

    private weak var session: ARSession?
    private var frameSync = XRFrameSync<ARFrame>()
    private var drawnTimestamp: TimeInterval?
    private let commandQueue: MTLCommandQueue
    private let imagePipeline: MTLRenderPipelineState
    private let linePipeline: MTLRenderPipelineState
    private var textureCache: CVMetalTextureCache?

    /// Fails on devices without Metal; every device that runs ARKit has it.
    init?(session: ARSession) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let commandQueue = device.makeCommandQueue(),
              let library = try? device.makeDefaultLibrary(bundle: .module),
              let imagePipeline = Self.makePipeline(device, library, "xrCameraImageVertex", "xrCameraImageFragment"),
              let linePipeline = Self.makePipeline(device, library, "xrLineVertex", "xrLineFragment")
        else { return nil }
        self.session = session
        self.commandQueue = commandQueue
        self.imagePipeline = imagePipeline
        self.linePipeline = linePipeline
        view = MTKView(frame: .zero, device: device)
        super.init()
        CVMetalTextureCacheCreate(nil, nil, device, nil, &textureCache)
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.preferredFramesPerSecond = 60
        view.isUserInteractionEnabled = false
        view.delegate = self
    }

    private static func makePipeline(
        _ device: MTLDevice,
        _ library: MTLLibrary,
        _ vertex: String,
        _ fragment: String
    ) -> MTLRenderPipelineState? {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: vertex)
        descriptor.fragmentFunction = library.makeFunction(name: fragment)
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        return try? device.makeRenderPipelineState(descriptor: descriptor)
    }

    /// The page finished drawing a frame (named by its page timestamp, or the last one sent): draw that frame's
    /// image now rather than at the next refresh, so the video doesn't trail the page's graphics.
    func pageDidRenderFrame(pageTimestamp: Int?) {
        guard frameSync.acknowledge(pageTimestamp: pageTimestamp, now: CACurrentMediaTime()) else { return }
        view.draw()
    }

    func reset() {
        frameSync.reset()
        drawnTimestamp = nil
    }

    var viewport: XRViewport {
        let orientation = view.window?.windowScene?.effectiveGeometry.interfaceOrientation ?? .portrait
        return XRViewport(size: view.bounds.size, orientation: orientation)
    }

    // MARK: - Frame selection

    private func selectFrame(now: TimeInterval) -> ARFrame? {
        guard let latest = session?.currentFrame else { return frameSync.displayed }
        return frameSync.update(latest: latest, timestamp: latest.timestamp, now: now) { frame in
            onNewFrame?(frame, viewport)
        }
    }

    // MARK: - Drawing

    private func draw(_ frame: ARFrame, viewport: XRViewport, encoder: MTLRenderCommandEncoder) -> [CVMetalTexture] {
        let pixelBuffer = frame.capturedImage
        guard let luma = texture(from: pixelBuffer, plane: 0, format: .r8Unorm),
              let chroma = texture(from: pixelBuffer, plane: 1, format: .rg8Unorm),
              let lumaTexture = CVMetalTextureGetTexture(luma),
              let chromaTexture = CVMetalTextureGetTexture(chroma)
        else { return [] }
        var vertices = imageVertices(for: frame, viewport: viewport)
        encoder.setRenderPipelineState(imagePipeline)
        encoder.setVertexBytes(&vertices, length: MemoryLayout<Float>.stride * vertices.count, index: 0)
        encoder.setFragmentTexture(lumaTexture, index: 0)
        encoder.setFragmentTexture(chromaTexture, index: 1)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        if showsPlanes { drawPlanes(in: frame, viewport: viewport, encoder: encoder) }
        return [luma, chroma]
    }

    /// A full-screen quad whose texture coordinates crop and rotate the camera image to fill the view.
    private func imageVertices(for frame: ARFrame, viewport: XRViewport) -> [Float] {
        let toImage = frame.displayTransform(for: viewport.orientation, viewportSize: viewport.size).inverted()
        // Clip-space corner, and the same corner in normalized view coordinates (origin top left).
        let corners: [(clip: SIMD2<Float>, view: CGPoint)] = [
            (SIMD2(-1, -1), CGPoint(x: 0, y: 1)), (SIMD2(1, -1), CGPoint(x: 1, y: 1)),
            (SIMD2(-1, 1), CGPoint(x: 0, y: 0)), (SIMD2(1, 1), CGPoint(x: 1, y: 0))
        ]
        return corners.flatMap { corner -> [Float] in
            let texCoord = corner.view.applying(toImage)
            return [corner.clip.x, corner.clip.y, Float(texCoord.x), Float(texCoord.y)]
        }
    }

    /// Width of the debug plane outlines, in points.
    static let planeOutlineWidth: CGFloat = 4

    private func drawPlanes(in frame: ARFrame, viewport: XRViewport, encoder: MTLRenderCommandEncoder) {
        let projection = frame.camera.projectionMatrix(
            for: viewport.orientation,
            viewportSize: viewport.size,
            zNear: 0.01,
            zFar: 100
        )
        let viewProjection = projection * frame.camera.viewMatrix(for: viewport.orientation)
        encoder.setRenderPipelineState(linePipeline)
        for case let plane as ARPlaneAnchor in frame.anchors {
            let boundary = plane.geometry.boundaryVertices
            guard boundary.count > 1 else { continue }
            var positions = (boundary + [boundary[0]]).flatMap { [$0.x, $0.y, $0.z] }
            var uniforms = XRLineUniforms(
                modelViewProjection: viewProjection * plane.transform,
                color: SIMD4(1, 0.85, 0, 1),
                viewportSize: SIMD2(Float(view.drawableSize.width), Float(view.drawableSize.height)),
                halfWidth: Float(Self.planeOutlineWidth * view.contentScaleFactor / 2)
            )
            let length = MemoryLayout<Float>.stride * positions.count
            guard let buffer = view.device?.makeBuffer(bytes: &positions, length: length) else { continue }
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<XRLineUniforms>.stride, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: boundary.count * 6)
        }
    }

    private func texture(from pixelBuffer: CVPixelBuffer, plane: Int, format: MTLPixelFormat) -> CVMetalTexture? {
        guard let textureCache else { return nil }
        var texture: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            nil,
            textureCache,
            pixelBuffer,
            nil,
            format,
            CVPixelBufferGetWidthOfPlane(pixelBuffer, plane),
            CVPixelBufferGetHeightOfPlane(pixelBuffer, plane),
            plane,
            &texture
        )
        return texture
    }
}

/// Keeps camera textures alive until the GPU finishes with them. They're never read or written after
/// encoding, so handing them to Metal's completion queue is safe.
private struct XRRetainedTextures: @unchecked Sendable {
    let textures: [CVMetalTexture]
}

/// Matches `LineUniforms` in XRShaders.metal.
private struct XRLineUniforms {
    var modelViewProjection: simd_float4x4
    var color: SIMD4<Float>
    var viewportSize: SIMD2<Float>
    var halfWidth: Float
}

extension XRCameraRenderer: MTKViewDelegate {
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        drawnTimestamp = nil
    }

    /// Runs every display refresh and when the page acknowledges a frame. A frame already on screen isn't drawn
    /// again.
    func draw(in view: MTKView) {
        guard let frame = selectFrame(now: CACurrentMediaTime()),
              frame.timestamp != drawnTimestamp,
              let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass)
        else { return }
        drawnTimestamp = frame.timestamp
        let textures = XRRetainedTextures(textures: draw(frame, viewport: viewport, encoder: encoder))
        encoder.endEncoding()
        // The Metal textures are only valid while their CVMetalTextures live, so hold them until the GPU is done.
        commandBuffer.addCompletedHandler { _ in withExtendedLifetime(textures) {} }
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}
