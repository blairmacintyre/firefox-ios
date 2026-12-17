// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit

/// Detection images the page created, and the page promises waiting on them.
@MainActor
struct XRDetectionImageState {
    /// Created images, by the page's ID for them.
    var referenceImages: [String: ARReferenceImage] = [:]
    /// Creation requests that arrived before the user answered the permission prompt.
    var pendingCreations: [(request: [String: Any], completion: XRSessionController.Completion)] = []
    /// Activated images not yet seen by ARKit, resolved when their anchor appears.
    var activations: [String: XRSessionController.PayloadCompletion] = [:]
    /// Re-activations waiting for the previous anchor of the same image to be removed.
    var reactivations: [String: XRSessionController.PayloadCompletion] = [:]

    /// Reference images that are active but haven't been detected yet.
    var awaitingDetection: Set<ARReferenceImage> {
        Set(activations.keys.compactMap { referenceImages[$0] })
    }

    mutating func failAllPending(reason: String) {
        pendingCreations.forEach { $0.completion(false, reason) }
        activations.values.forEach { $0(false, reason, nil) }
        reactivations.values.forEach { $0(false, reason, nil) }
        pendingCreations.removeAll()
        activations.removeAll()
        reactivations.removeAll()
    }

    mutating func removeAll() {
        referenceImages.removeAll()
        pendingCreations.removeAll()
        activations.removeAll()
        reactivations.removeAll()
    }
}

extension XRSessionController {
    /// Builds an `ARReferenceImage` from a v1 `createImageAnchor` body: base64 RGBA pixels plus sizes.
    static func referenceImage(from request: [String: Any]) -> ARReferenceImage? {
        guard let name = request[XRKey.uid] as? String,
              let base64 = request["buffer"] as? String,
              let width = (request["imageWidth"] as? NSNumber)?.intValue,
              let height = (request["imageHeight"] as? NSNumber)?.intValue,
              let physicalWidth = (request["physicalWidth"] as? NSNumber)?.doubleValue,
              width > 0, height > 0, physicalWidth > 0,
              let pixels = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
              pixels.count >= width * height * 4,
              let provider = CGDataProvider(data: pixels as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let cgImage = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              )
        else { return nil }
        let image = ARReferenceImage(cgImage, orientation: .up, physicalWidth: CGFloat(physicalWidth))
        image.name = name
        return image
    }

    func createDetectionImage(_ request: [String: Any], completion: @escaping Completion) {
        switch authorization {
        case .worldSensing, .videoCameraAccess:
            completion(addReferenceImage(from: request), nil)
        case .notDetermined:
            images.pendingCreations.append((request, completion))
        case .minimal, .denied:
            completion(false, "The user denied access to world sensing data")
        }
    }

    func createPendingDetectionImages() {
        let pending = images.pendingCreations
        images.pendingCreations.removeAll()
        for (request, completion) in pending {
            let created = addReferenceImage(from: request)
            completion(created, created ? nil : "Error creating the ARReferenceImage")
        }
    }

    private func addReferenceImage(from request: [String: Any]) -> Bool {
        guard let image = Self.referenceImage(from: request), let name = image.name else { return false }
        images.referenceImages[name] = image
        return true
    }

    /// Starts looking for a created image. The completion runs when ARKit finds it.
    func activateDetectionImage(_ name: String, completion: @escaping PayloadCompletion) {
        guard let world = configuration as? ARWorldTrackingConfiguration else {
            completion(false, "Cannot activate a detection image when using the front facing camera", nil)
            return
        }
        guard let image = images.referenceImages[name] else {
            completion(false, "The image \(name) doesn't exist", nil)
            return
        }
        if !world.detectionImages.contains(image) {
            world.detectionImages.insert(image)
            images.activations[name] = completion
            run(options: [])
        } else if let earlier = images.activations[name] {
            earlier(false, "Image reactivated, only one activation can be pending at a time", nil)
            images.activations[name] = completion
        } else if let found = session.currentFrame?.anchors.first(where: {
            ($0 as? ARImageAnchor)?.referenceImage == image
        }) {
            // Already found: remove its anchor so ARKit reports it again, and activate once it's gone.
            images.reactivations[name] = completion
            world.detectionImages.remove(image)
            run(options: [])
            session.remove(anchor: found)
        } else {
            images.activations[name] = completion
        }
    }

    func deactivateDetectionImage(_ name: String, completion: Completion) {
        guard let world = configuration as? ARWorldTrackingConfiguration else {
            completion(false, "Cannot deactivate a detection image when using the front facing camera")
            return
        }
        guard let image = images.referenceImages[name], world.detectionImages.contains(image) else {
            completion(false, "The image attempting to be deactivated doesn't exist")
            return
        }
        images.activations.removeValue(forKey: name)?(false, "The image has been deactivated", nil)
        world.detectionImages.remove(image)
        run(options: [])
        completion(true, nil)
    }

    func destroyDetectionImage(_ name: String, completion: Completion) {
        guard let image = images.referenceImages.removeValue(forKey: name) else {
            completion(false, "The image doesn't exist")
            return
        }
        images.activations.removeValue(forKey: name)?(false, "The image has been deactivated and destroyed", nil)
        if let world = configuration as? ARWorldTrackingConfiguration, world.detectionImages.contains(image) {
            world.detectionImages.remove(image)
            run(options: [])
        }
        completion(true, nil)
    }

    func setNumberOfTrackedImages(_ count: Int) {
        guard let world = configuration as? ARWorldTrackingConfiguration else { return }
        world.maximumNumberOfTrackedImages = max(0, count)
        run(options: [])
    }

    func imageAnchorDetected(_ anchor: ARImageAnchor) {
        guard let name = anchor.referenceImage.name,
              let completion = images.activations.removeValue(forKey: name)
        else { return }
        guard authorization.allowsWorldSensing else {
            completion(false, "The user denied access to world sensing data", nil)
            return
        }
        completion(true, nil, XRAnchorPayload.make(for: anchor, id: name, geometryArrays: geometryArrays))
    }

    func imageAnchorRemoved(_ anchor: ARImageAnchor) {
        guard let name = anchor.referenceImage.name,
              let completion = images.reactivations.removeValue(forKey: name)
        else { return }
        activateDetectionImage(name, completion: completion)
    }
}
