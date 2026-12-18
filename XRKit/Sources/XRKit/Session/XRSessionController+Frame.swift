// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit

/// How the page's view relates to the camera image, needed for projection matrices and hit tests.
struct XRViewport {
    let size: CGSize
    let orientation: UIInterfaceOrientation
}

/// Projection planes used for the camera matrices sent to the page; the JS layer applies the page's own range.
enum XRProjection {
    static let zNear: Float = 0.001
    static let zFar: Float = 1000
}

extension XRSessionController {
    func projectionMatrix(for frame: ARFrame, viewport: XRViewport) -> simd_float4x4 {
        frame.camera.projectionMatrix(
            for: viewport.orientation,
            viewportSize: viewport.size,
            zNear: CGFloat(XRProjection.zNear),
            zFar: CGFloat(XRProjection.zFar)
        )
    }
}
