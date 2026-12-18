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

    /// What a session at the requested level shares, one item per level, as an SF Symbol name and a description.
    static func features(for requested: XRAuthorization,
                         wantsWorldMap: Bool = false) -> [(symbol: String, text: String)] {
        let level = effectiveLevel(of: requested)
        var features = [(symbol: "camera.viewfinder", text: XRStrings.featureMinimal)]
        if level >= .worldSensing {
            features.append((symbol: "square.3.layers.3d", text: XRStrings.featureWorldSensing))
        }
        if level >= .videoCameraAccess {
            features.append((symbol: "camera", text: XRStrings.featureCamera))
        }
        if wantsWorldMap {
            features.append((symbol: "map", text: XRStrings.featureWorldMap))
        }
        return features
    }

    /// A short name for a granted level, as listed in Settings.
    static func name(of granted: XRAuthorization) -> String {
        switch granted {
        case .videoCameraAccess: return XRStrings.levelCamera
        case .worldSensing: return XRStrings.levelWorldSensing
        default: return XRStrings.levelMinimal
        }
    }

    /// A short description of a grant, as listed in Settings.
    static func name(of grant: XRSessionGrant) -> String {
        let level = name(of: grant.authorization)
        return grant.worldMap ? String(format: XRStrings.levelWithWorldMap, level) : level
    }
}

/// A site with a saved AR permission.
struct XRSavedSite: Equatable {
    let origin: String
    let granted: XRSessionGrant
}

/// The user's answer in the permission prompt.
struct XRPermissionAnswer: Equatable {
    let grant: XRSessionGrant
    /// Whether to reuse the answer for later requests from the site.
    let remember: Bool
}

/// Remembers grants per origin. Grants from normal tabs are saved in `defaults` when one is given; grants from
/// private tabs, or with no `defaults`, last until the app quits. Refusals are not remembered, so a page can ask again.
struct XRPermissionStore {
    static let defaultsKey = "WebXRSitePermissions"

    private struct Key: Hashable {
        let origin: String
        let isPrivate: Bool
    }

    private struct Answer {
        let requested: XRAuthorization
        let requestedWorldMap: Bool
        let granted: XRSessionGrant

        /// Saved as `[requested, granted, requestedWorldMap, grantedWorldMap]`, the booleans as 0 or 1.
        var savedValue: [Int] {
            [requested.rawValue, granted.authorization.rawValue, requestedWorldMap ? 1 : 0, granted.worldMap ? 1 : 0]
        }

        init(requested: XRAuthorization, requestedWorldMap: Bool, granted: XRSessionGrant) {
            self.requested = requested
            self.requestedWorldMap = requestedWorldMap
            self.granted = granted
        }

        init?(savedValue values: [Int]) {
            guard values.count == 2 || values.count == 4,
                  let requested = XRAuthorization(rawValue: values[0]),
                  let granted = XRAuthorization(rawValue: values[1]),
                  granted.allowsSession
            else { return nil }
            let worldMap = values.count == 4 ? (values[2] != 0, values[3] != 0) : (false, false)
            self.init(
                requested: requested,
                requestedWorldMap: worldMap.0,
                granted: XRSessionGrant(authorization: granted, worldMap: worldMap.1)
            )
        }
    }

    private let defaults: UserDefaults?
    private var memory: [Key: Answer] = [:]

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
    }

    /// The earlier answer, if it covered a request at least as broad as this one.
    func grant(for request: XRSessionRequest, isPrivate: Bool) -> XRSessionGrant? {
        let level = XRPermissionPrompt.effectiveLevel(of: request.requested)
        guard let answer = answer(for: Key(origin: request.origin, isPrivate: isPrivate)),
              level <= answer.requested,
              !request.wantsWorldMap || answer.requestedWorldMap
        else { return nil }
        return XRSessionGrant(
            authorization: min(answer.granted.authorization, level),
            worldMap: answer.granted.worldMap && request.wantsWorldMap
        )
    }

    mutating func remember(_ grant: XRSessionGrant, for request: XRSessionRequest, isPrivate: Bool) {
        let key = Key(origin: request.origin, isPrivate: isPrivate)
        let answer = grant.authorization.allowsSession
            ? Answer(
                requested: XRPermissionPrompt.effectiveLevel(of: request.requested),
                requestedWorldMap: request.wantsWorldMap,
                granted: grant
            )
            : nil
        if !isPrivate, let defaults {
            var saved = savedAnswers(in: defaults)
            saved[request.origin] = answer?.savedValue
            defaults.set(saved, forKey: Self.defaultsKey)
        } else {
            memory[key] = answer
        }
    }

    /// Sites with a grant from normal tabs, sorted by origin.
    var savedSites: [XRSavedSite] {
        let answers: [(String, Answer)]
        if let defaults {
            answers = savedAnswers(in: defaults).compactMap { origin, values in
                Answer(savedValue: values).map { (origin, $0) }
            }
        } else {
            answers = memory.compactMap { $0.key.isPrivate ? nil : ($0.key.origin, $0.value) }
        }
        return answers.map { XRSavedSite(origin: $0.0, granted: $0.1.granted) }.sorted { $0.origin < $1.origin }
    }

    mutating func forget(origin: String) {
        memory[Key(origin: origin, isPrivate: false)] = nil
        memory[Key(origin: origin, isPrivate: true)] = nil
        guard let defaults else { return }
        var saved = savedAnswers(in: defaults)
        saved[origin] = nil
        defaults.set(saved, forKey: Self.defaultsKey)
    }

    mutating func forgetAll() {
        memory.removeAll()
        defaults?.removeObject(forKey: Self.defaultsKey)
    }

    private func answer(for key: Key) -> Answer? {
        guard !key.isPrivate, let defaults else { return memory[key] }
        return savedAnswers(in: defaults)[key.origin].flatMap(Answer.init(savedValue:))
    }

    private func savedAnswers(in defaults: UserDefaults) -> [String: [Int]] {
        defaults.dictionary(forKey: Self.defaultsKey) as? [String: [Int]] ?? [:]
    }
}

@MainActor
protocol XRPermissionPrompting {
    func requestAuthorization(
        for request: XRSessionRequest,
        isPrivate: Bool,
        host: XRSessionHosting?
    ) async -> XRPermissionAnswer
}

/// Asks with `XRPermissionViewController`, presented as a sheet over the browser.
struct XRSheetPermissionPrompter: XRPermissionPrompting {
    func requestAuthorization(
        for request: XRSessionRequest,
        isPrivate: Bool,
        host: XRSessionHosting?
    ) async -> XRPermissionAnswer {
        guard let host else { return XRPermissionAnswer(grant: .denied, remember: false) }
        return await withCheckedContinuation { continuation in
            let prompt = XRPermissionViewController(request: request, offersRemember: !isPrivate) { answer in
                continuation.resume(returning: answer)
            }
            host.presentXRPrompt(prompt)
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
    static let promptSiteWants = String(
        localized: "WebXR.Permission.SiteWants",
        defaultValue: "%@ wants to:",
        table: "WebXR",
        comment: "Line above the list of what an AR session shares, in the permission prompt. %@ is the website's origin."
    )
    static let featureMinimal = String(
        localized: "WebXR.Permission.Feature.Minimal",
        defaultValue: "Show content over your camera view and follow how your device moves",
        table: "WebXR",
        comment: "Item in the AR permission prompt: what every AR session shares."
    )
    static let featureWorldSensing = String(
        localized: "WebXR.Permission.Feature.WorldSensing",
        defaultValue: "Detect surfaces, faces, depth and lighting around you",
        table: "WebXR",
        comment: "Item in the AR permission prompt: what world sensing shares."
    )
    static let featureCamera = String(
        localized: "WebXR.Permission.Feature.Camera",
        defaultValue: "See images from your camera",
        table: "WebXR",
        comment: "Item in the AR permission prompt: what camera access shares."
    )
    static let featureWorldMap = String(
        localized: "WebXR.Permission.Feature.WorldMap",
        defaultValue: "Save a map of this room and restore it later",
        table: "WebXR",
        comment: "Item in the AR permission prompt: the page asks to save and restore maps of the room."
    )
    static let promptAllowWorldMap = String(
        localized: "WebXR.Permission.AllowWorldMap",
        defaultValue: "Allow Room Maps",
        table: "WebXR",
        comment: "Switch in the AR permission prompt that lets the page save and restore maps of the room."
    )
    static let levelWithWorldMap = String(
        localized: "WebXR.Level.WithWorldMap",
        defaultValue: "%@, Room Maps",
        table: "WebXR",
        comment: "Saved AR permission in WebXR settings that includes room maps. %@ is the permission level name."
    )
    static let promptRemember = String(
        localized: "WebXR.Permission.Remember",
        defaultValue: "Remember for This Site",
        table: "WebXR",
        comment: "Switch in the AR permission prompt that saves the answer for the website."
    )
    static let levelMinimal = String(
        localized: "WebXR.Level.Minimal",
        defaultValue: "Basic AR",
        table: "WebXR",
        comment: "Name of the AR permission level that shares only device motion, listed in WebXR settings."
    )
    static let levelWorldSensing = String(
        localized: "WebXR.Level.WorldSensing",
        defaultValue: "World Sensing",
        table: "WebXR",
        comment: "Name of the AR permission level that shares surfaces, depth and lighting, listed in WebXR settings."
    )
    static let levelCamera = String(
        localized: "WebXR.Level.Camera",
        defaultValue: "Camera Access",
        table: "WebXR",
        comment: "Name of the AR permission level that also shares camera images, listed in WebXR settings."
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
    static let settingsTitle = String(
        localized: "WebXR.Settings.Title",
        defaultValue: "WebXR",
        table: "WebXR",
        comment: "Title of the WebXR settings screen and of its row in Settings."
    )
    static let settingsLayerSection = String(
        localized: "WebXR.Settings.Layer.Section",
        defaultValue: "JS Layer",
        table: "WebXR",
        comment: "Section title in WebXR settings for where the WebXR JavaScript is loaded from."
    )
    static let settingsLayerPlaceholder = String(
        localized: "WebXR.Settings.Layer.Placeholder",
        defaultValue: "Built-in copy",
        table: "WebXR",
        comment: "Placeholder of the WebXR JS layer address field when it is empty."
    )
    static let settingsLayerFooter = String(
        localized: "WebXR.Settings.Layer.Footer",
        defaultValue: "For testing: a JS layer to load instead of the built-in copy, from the next AR session on.",
        table: "WebXR",
        comment: "Footer of the WebXR JS layer section in WebXR settings."
    )
    static let settingsLayerReset = String(
        localized: "WebXR.Settings.Layer.Reset",
        defaultValue: "Use Built-in Copy",
        table: "WebXR",
        comment: "Button in WebXR settings that clears the JS layer address."
    )
    static let settingsVideoDelaySection = String(
        localized: "WebXR.Settings.VideoDelay.Section",
        defaultValue: "Video Delay",
        table: "WebXR",
        comment: "Section title in WebXR settings for how long camera images are held."
    )
    static let settingsVideoDelayNone = String(
        localized: "WebXR.Settings.VideoDelay.None",
        defaultValue: "None",
        table: "WebXR",
        comment: "Video delay choice in WebXR settings: camera images are not held."
    )
    static let settingsVideoDelayOne = String(
        localized: "WebXR.Settings.VideoDelay.One",
        defaultValue: "1 Frame",
        table: "WebXR",
        comment: "Video delay choice in WebXR settings: camera images are held one display frame."
    )
    static let settingsVideoDelayFrames = String(
        localized: "WebXR.Settings.VideoDelay.Frames",
        defaultValue: "%d Frames",
        table: "WebXR",
        comment: "Video delay choice in WebXR settings. %d is a number of display frames, 2 or more."
    )
    static let settingsVideoDelayFooter = String(
        localized: "WebXR.Settings.VideoDelay.Footer",
        defaultValue: "How long the camera image waits after the page draws, so the video lines up with the graphics.",
        table: "WebXR",
        comment: "Footer of the video delay section in WebXR settings."
    )
    static let settingsSitesSection = String(
        localized: "WebXR.Settings.Sites.Section",
        defaultValue: "Site Permissions",
        table: "WebXR",
        comment: "Section title in WebXR settings listing websites with saved AR permissions."
    )
    static let settingsSitesEmpty = String(
        localized: "WebXR.Settings.Sites.Empty",
        defaultValue: "No saved permissions",
        table: "WebXR",
        comment: "Shown in WebXR settings when no website has a saved AR permission."
    )
    static let settingsSitesFooter = String(
        localized: "WebXR.Settings.Sites.Footer",
        defaultValue: "Tap a site to remove its permission. Permissions from private tabs are not saved.",
        table: "WebXR",
        comment: "Footer of the site permissions section in WebXR settings."
    )
    static let settingsSitesRemoveAll = String(
        localized: "WebXR.Settings.Sites.RemoveAll",
        defaultValue: "Remove All",
        table: "WebXR",
        comment: "Button in WebXR settings that removes every saved AR permission."
    )
    static let settingsSitesRemove = String(
        localized: "WebXR.Settings.Sites.Remove",
        defaultValue: "Remove",
        table: "WebXR",
        comment: "Action that removes a website's saved AR permission."
    )
    static let cancel = String(
        localized: "WebXR.Cancel",
        defaultValue: "Cancel",
        table: "WebXR",
        comment: "Cancels a WebXR menu or confirmation."
    )
    static let menuResetTracking = String(
        localized: "WebXR.Menu.ResetTracking",
        defaultValue: "Reset Tracking",
        table: "WebXR",
        comment: "Item in the AR session menu that restarts device tracking and clears anchors."
    )
    static let menuShowSurfaces = String(
        localized: "WebXR.Menu.ShowSurfaces",
        defaultValue: "Show Surfaces",
        table: "WebXR",
        comment: "Item in the AR session menu that outlines detected surfaces over the camera view."
    )
    static let menuHideSurfaces = String(
        localized: "WebXR.Menu.HideSurfaces",
        defaultValue: "Hide Surfaces",
        table: "WebXR",
        comment: "Item in the AR session menu that stops outlining detected surfaces."
    )
    static let menuExit = String(
        localized: "WebXR.Menu.Exit",
        defaultValue: "Exit AR",
        table: "WebXR",
        comment: "Item in the AR session menu that ends the session."
    )
    static let trackingReset = String(
        localized: "WebXR.Session.TrackingReset",
        defaultValue: "Tracking reset",
        table: "WebXR",
        comment: "Shown briefly after the user resets tracking in an AR session."
    )
    static let serverTitle = String(
        localized: "WebXR.Server.Title",
        defaultValue: "Local Web Server",
        table: "WebXR",
        comment: "Title of the local web server setting and screen in WebXR settings."
    )
    static let serverSection = String(
        localized: "WebXR.Server.Section",
        defaultValue: "Server",
        table: "WebXR",
        comment: "Section title for the local web server's on/off switch and port."
    )
    static let serverRunning = String(
        localized: "WebXR.Server.Running",
        defaultValue: "Serving at %@ while the app is open. Only this device can reach it.",
        table: "WebXR",
        comment: "Footer when the local web server is running. %@ is its address, such as http://localhost:8080/."
    )
    static let serverStopped = String(
        localized: "WebXR.Server.Stopped",
        defaultValue: "Off. Turn it on to load the sites below without a network connection.",
        table: "WebXR",
        comment: "Footer when the local web server is off."
    )
    static let serverFailed = String(
        localized: "WebXR.Server.Failed",
        defaultValue: "Could not start: %@ Try another port.",
        table: "WebXR",
        comment: "Footer when the local web server failed to start. %@ is the error message."
    )
    static let serverSitesSection = String(
        localized: "WebXR.Server.Sites.Section",
        defaultValue: "Sites",
        table: "WebXR",
        comment: "Section title listing the websites imported into the local web server."
    )
    static let serverSitesFooter = String(
        localized: "WebXR.Server.Sites.Footer",
        defaultValue: """
        Each site comes from a .zip file and is served at %@<name>/. \
        If all its files are inside one folder, that folder becomes the site.
        """,
        table: "WebXR",
        comment: "Footer of the local sites list. %@ is the server address, such as http://localhost:8080/."
    )
    static let serverAddFromFiles = String(
        localized: "WebXR.Server.AddFromFiles",
        defaultValue: "Add .zip from Files…",
        table: "WebXR",
        comment: "Row that imports a website from a .zip file chosen in the Files app."
    )
    static let serverAddFromURL = String(
        localized: "WebXR.Server.AddFromURL",
        defaultValue: "Download .zip from URL…",
        table: "WebXR",
        comment: "Row that downloads a .zip file from a web address and imports it as a website."
    )
    static let serverAddTitle = String(
        localized: "WebXR.Server.AddTitle",
        defaultValue: "Add Site",
        table: "WebXR",
        comment: "Title of the prompt that asks for the name of a new local site."
    )
    static let serverNameMessage = String(
        localized: "WebXR.Server.NameMessage",
        defaultValue: "Letters, digits, - _ and . only. The name is part of the site's address.",
        table: "WebXR",
        comment: "Explains which characters a local site name can use."
    )
    static let serverDownloadMessage = String(
        localized: "WebXR.Server.DownloadMessage",
        defaultValue: "The address of a .zip file containing the site.",
        table: "WebXR",
        comment: "Message in the prompt for a .zip file's web address."
    )
    static let serverDownload = String(
        localized: "WebXR.Server.Download",
        defaultValue: "Download",
        table: "WebXR",
        comment: "Button that starts downloading a .zip file."
    )
    static let serverSave = String(
        localized: "WebXR.Server.Save",
        defaultValue: "Save",
        table: "WebXR",
        comment: "Button that confirms a local site name."
    )
    static let serverOpen = String(
        localized: "WebXR.Server.Open",
        defaultValue: "Open in New Tab",
        table: "WebXR",
        comment: "Action that opens a local site in a new browser tab."
    )
    static let serverCopyAddress = String(
        localized: "WebXR.Server.CopyAddress",
        defaultValue: "Copy Address",
        table: "WebXR",
        comment: "Action that copies a local site's address."
    )
    static let serverRename = String(
        localized: "WebXR.Server.Rename",
        defaultValue: "Rename",
        table: "WebXR",
        comment: "Action that renames a local site."
    )
    static let serverReplace = String(
        localized: "WebXR.Server.Replace",
        defaultValue: "Replace…",
        table: "WebXR",
        comment: "Action that replaces a local site's files with another .zip file."
    )
    static let serverReplaceConfirm = String(
        localized: "WebXR.Server.ReplaceConfirm",
        defaultValue: "Replace “%@”?",
        table: "WebXR",
        comment: "Asks before replacing an existing local site. %@ is the site name."
    )
    static let serverDelete = String(
        localized: "WebXR.Server.Delete",
        defaultValue: "Delete",
        table: "WebXR",
        comment: "Action that deletes a local site."
    )
    static let serverImporting = String(
        localized: "WebXR.Server.Importing",
        defaultValue: "Adding Site…",
        table: "WebXR",
        comment: "Shown while a .zip file is downloaded or unpacked."
    )
    static let serverErrorTitle = String(
        localized: "WebXR.Server.ErrorTitle",
        defaultValue: "Couldn’t Add Site",
        table: "WebXR",
        comment: "Title of the alert when importing or changing a local site fails."
    )
    static let serverOK = String(
        localized: "WebXR.Server.OK",
        defaultValue: "OK",
        table: "WebXR",
        comment: "Dismisses an error alert."
    )
    static let serverInvalidName = String(
        localized: "WebXR.Server.InvalidName",
        defaultValue: "Use only letters, digits, - _ and ., not starting with a dot.",
        table: "WebXR",
        comment: "Error when a local site name has characters that are not allowed."
    )
    static let serverNameTaken = String(
        localized: "WebXR.Server.NameTaken",
        defaultValue: "Another site already has that name.",
        table: "WebXR",
        comment: "Error when renaming a local site to a name already in use."
    )
    static let serverEmptyZip = String(
        localized: "WebXR.Server.EmptyZip",
        defaultValue: "The .zip file is empty.",
        table: "WebXR",
        comment: "Error when an imported .zip file has no files."
    )
    static let serverBadZip = String(
        localized: "WebXR.Server.BadZip",
        defaultValue: "This file isn’t a .zip file that can be read.",
        table: "WebXR",
        comment: "Error when an imported file is not a readable .zip file."
    )
    static let serverOff = String(
        localized: "WebXR.Server.Off",
        defaultValue: "Off",
        table: "WebXR",
        comment: "Status of the local web server row in WebXR settings when the server is off."
    )
}
