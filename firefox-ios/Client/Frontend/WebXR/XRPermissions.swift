// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import UIKit
import XRKit

/// One button in the permission prompt.
struct XRPermissionChoice: Equatable {
    let title: String
    let authorization: XRAuthorization
}

enum XRPermissionPrompt {
    /// The level a request needs at least: every session shows the camera and tracks the device.
    static func effectiveLevel(of requested: XRAuthorization) -> XRAuthorization {
        max(requested, .minimal)
    }

    /// The grants offered for a request, most permissive first, ending with a refusal.
    static func choices(for requested: XRAuthorization) -> [XRPermissionChoice] {
        let level = effectiveLevel(of: requested)
        var choices: [XRPermissionChoice] = []
        if level >= .videoCameraAccess {
            choices.append(XRPermissionChoice(title: XRStrings.allowCamera, authorization: .videoCameraAccess))
        }
        if level >= .worldSensing {
            choices.append(XRPermissionChoice(title: XRStrings.allowWorldSensing, authorization: .worldSensing))
        }
        let minimalTitle = level == .minimal ? XRStrings.allow : XRStrings.allowMinimal
        choices.append(XRPermissionChoice(title: minimalTitle, authorization: .minimal))
        choices.append(XRPermissionChoice(title: XRStrings.deny, authorization: .denied))
        return choices
    }

    static func message(for request: XRSessionRequest) -> String {
        switch effectiveLevel(of: request.requested) {
        case .videoCameraAccess: return String(format: XRStrings.messageCamera, request.origin)
        case .worldSensing: return String(format: XRStrings.messageWorldSensing, request.origin)
        default: return String(format: XRStrings.messageMinimal, request.origin)
        }
    }
}

/// Remembers the user's answers per origin until the app quits. Refusals are not remembered, so a page can ask again.
struct XRPermissionStore {
    private struct Key: Hashable {
        let origin: String
        let isPrivate: Bool
    }

    private struct Answer {
        let requested: XRAuthorization
        let granted: XRAuthorization
    }

    private var answers: [Key: Answer] = [:]

    /// The earlier answer, if it covered a request at least as broad as this one.
    func authorization(for request: XRSessionRequest, isPrivate: Bool) -> XRAuthorization? {
        let level = XRPermissionPrompt.effectiveLevel(of: request.requested)
        guard let answer = answers[Key(origin: request.origin, isPrivate: isPrivate)],
              level <= answer.requested
        else { return nil }
        return min(answer.granted, level)
    }

    mutating func remember(_ granted: XRAuthorization, for request: XRSessionRequest, isPrivate: Bool) {
        let key = Key(origin: request.origin, isPrivate: isPrivate)
        guard granted.allowsSession else {
            answers[key] = nil
            return
        }
        answers[key] = Answer(requested: XRPermissionPrompt.effectiveLevel(of: request.requested), granted: granted)
    }
}

@MainActor
protocol XRPermissionPrompting {
    func requestAuthorization(for request: XRSessionRequest, host: XRSessionHosting?) async -> XRAuthorization
}

/// Asks with an alert. Placeholder until the permission UI of Phase 5.
struct XRAlertPermissionPrompter: XRPermissionPrompting {
    func requestAuthorization(for request: XRSessionRequest, host: XRSessionHosting?) async -> XRAuthorization {
        guard let host else { return .denied }
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(
                title: XRStrings.promptTitle,
                message: XRPermissionPrompt.message(for: request),
                preferredStyle: .alert
            )
            for choice in XRPermissionPrompt.choices(for: request.requested) {
                let style: UIAlertAction.Style = choice.authorization.allowsSession ? .default : .cancel
                alert.addAction(UIAlertAction(title: choice.title, style: style) { _ in
                    continuation.resume(returning: choice.authorization)
                })
            }
            host.presentXRAlert(alert)
        }
    }
}

enum XRStrings {
    static let promptTitle = String(
        localized: "WebXR.Permission.Title",
        defaultValue: "Start Augmented Reality?",
        table: "WebXR",
        comment: "Title of the prompt shown when a web page asks to start an augmented reality session."
    )
    static let messageMinimal = String(
        localized: "WebXR.Permission.Message.Minimal",
        defaultValue: "%@ wants to show content over your camera. It will know how your device moves, not what you see.",
        table: "WebXR",
        comment: "Message of the AR permission prompt for a basic session. %@ is the website's origin."
    )
    static let messageWorldSensing = String(
        localized: "WebXR.Permission.Message.WorldSensing",
        defaultValue: "%@ wants to show content over your camera view and detect surfaces, faces and lighting around you.",
        table: "WebXR",
        comment: "Message of the AR permission prompt when the page asks for world sensing. %@ is the website's origin."
    )
    static let messageCamera = String(
        localized: "WebXR.Permission.Message.Camera",
        defaultValue: "%@ wants to show content over your camera view, detect surfaces around you and see camera images.",
        table: "WebXR",
        comment: "Message of the AR permission prompt when the page asks for camera images. %@ is the website's origin."
    )
    static let allow = String(
        localized: "WebXR.Permission.Allow",
        defaultValue: "Allow",
        table: "WebXR",
        comment: "Button in the AR permission prompt that starts a basic session."
    )
    static let allowMinimal = String(
        localized: "WebXR.Permission.AllowMinimal",
        defaultValue: "Allow Basic AR Only",
        table: "WebXR",
        comment: "Button in the AR permission prompt that starts a session without sharing world sensing data."
    )
    static let allowWorldSensing = String(
        localized: "WebXR.Permission.AllowWorldSensing",
        defaultValue: "Allow World Sensing",
        table: "WebXR",
        comment: "Button in the AR permission prompt that shares detected surfaces, faces and lighting with the page."
    )
    static let allowCamera = String(
        localized: "WebXR.Permission.AllowCamera",
        defaultValue: "Allow Camera Access",
        table: "WebXR",
        comment: "Button in the AR permission prompt that also shares camera images with the page."
    )
    static let deny = String(
        localized: "WebXR.Permission.Deny",
        defaultValue: "Don’t Allow",
        table: "WebXR",
        comment: "Button in the AR permission prompt that refuses the session."
    )
    static let videoDelay = String(
        localized: "WebXR.Session.VideoDelay",
        defaultValue: "Video delay: %d frames",
        table: "WebXR",
        comment: "Shown briefly when the developer changes how long camera images are held. %d is a number of frames."
    )
    static let close = String(
        localized: "WebXR.Session.Close",
        defaultValue: "Stop AR Session",
        table: "WebXR",
        comment: "Accessibility label of the button that ends an augmented reality session."
    )
}
