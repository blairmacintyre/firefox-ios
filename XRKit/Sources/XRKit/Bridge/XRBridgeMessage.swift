// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// The native↔JS bridge protocol version spoken by this build.
///
/// Version 1 is the message set of the 2020 WebXR Viewer polyfill (`webxr-ios-js`, `dist/webxr.js` and
/// `dist/webxr-2.0.js`). Version 2 is built around the current WebXR modules (`XRProtocolV2`). A page speaks one
/// or the other, chosen by the message handler it posts to.
public enum XRBridgeProtocol {
    public static let versions = [1, 2]
    /// Every message handler name the page may post to.
    public static var messageHandlerNames: [String] {
        XRBridgeMessage.allCases.map(\.rawValue) + [XRProtocolV2.handlerName]
    }
}

/// Messages the page posts to native, each through `window.webkit.messageHandlers.<rawValue>`.
public enum XRBridgeMessage: String, CaseIterable, Sendable {
    case initAR
    case requestSession
    case watchAR
    case stopAR
    case onUpdate
    case setUIOptions
    case hitTest
    case addAnchor
    case removeAnchors
    case createImageAnchor
    case activateDetectionImage
    case deactivateDetectionImage
    case destroyImageAnchor
    /// The name the 2020 native code listened for; the polyfill sends `destroyImageAnchor`.
    case destroyDetectionImage
    case setNumberOfTrackedImages
    case requestComputerVisionData
    case startSendingComputerVisionData
    case stopSendingComputerVisionData
    case getWorldMap
    case setWorldMap
}

/// Global functions the v1 polyfill defines on `window` for native to call.
enum XRPageEvent: String {
    case didMoveBackground = "arkitDidMoveBackground"
    case willEnterForeground = "arkitWillEnterForeground"
    case interrupted = "arkitInterrupted"
    case interruptionEnded = "arkitInterruptionEnded"
    case showDebug = "arkitShowDebug"
    case windowResize = "arkitWindowResize"
    case error = "onError"
    case trackingChanged = "arTrackingChanged"
    case computerVisionData = "onComputerVisionData"
    case nativeTime = "setNativeTime"
    case userGrantedComputerVisionData
    case userGrantedWorldSensingData
    case userStoppedAR
}

/// Keys used in v1 message bodies and in the frame data sent back to the page.
enum XRKey {
    static let callback = "callback"
    static let dataCallback = "data_callback"
    static let options = "options"
    static let ui = "ui"
    static let geometryArrays = "geometry_arrays"
    static let type = "type"
    static let x = "x"
    static let y = "y"
    static let transform = "transform"
    static let uuid = "uuid"
    static let uid = "uid"
    static let numberOfTrackedImages = "numberOfTrackedImages"
    static let worldMap = "worldMap"

    static let computerVisionData = "computer_vision_data"
    static let worldSensing = "worldSensing"
    static let alignEUS = "alignEUS"
    static let lightIntensity = "light_intensity"
    static let camera = "camera"
    static let objects = "objects"

    static let timestamp = "timestamp"
    static let worldMappingStatus = "worldMappingStatus"
    static let light = "light"
    static let ambientColorTemperature = "ambient_color_temperature"
    static let primaryLightDirection = "primary_light_direction"
    static let primaryLightIntensity = "primary_light_intensity"
    static let projectionCamera = "projection_camera"
    static let cameraTransform = "camera_transform"
    static let cameraView = "camera_view"
    static let removedObjects = "removedObjects"
    static let newObjects = "newObjects"
    static let geoaligned = "geoaligned"
    static let videoAccess = "videoAccess"

    static let mustSend = "mustSend"
    static let geometry = "geometry"
    static let blendShapes = "blendShapes"
    static let planeCenter = "plane_center"
    static let planeExtent = "plane_extent"
    static let planeAlignment = "plane_alignment"
    static let worldTransform = "world_transform"
    static let localTransform = "local_transform"
    static let distance = "distance"
    static let anchorTransform = "anchor_transform"
    static let anchorCenter = "anchor_center"
    static let anchorExtent = "anchor_extent"
}

/// Projection planes used for the camera matrices sent to the page.
enum XRProjection {
    static let zNear: Float = 0.001
    static let zFar: Float = 1000
}
