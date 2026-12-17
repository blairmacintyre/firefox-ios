// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Keeps the camera image on screen in step with the frame the page last drew.
///
/// Native sends the page the pose for camera frame N, the page draws with it and posts `onUpdate`, and only
/// then is frame N's image shown, so virtual content and video match. Pages that never post `onUpdate`
/// (the `dist/webxr.js` polyfill) get every frame and see the newest image, unsynchronized. A page that stops
/// answering is sent the next frame after `timeout`, so a stalled page can't freeze the camera.
struct XRFrameSync {
    var timeout: TimeInterval = 0.25

    /// Turned on by the first acknowledgement and kept for the rest of the session.
    private(set) var isSynchronized = false
    private(set) var lastSentTimestamp: TimeInterval?
    private(set) var displayedTimestamp: TimeInterval?
    private var outstanding: (timestamp: TimeInterval, sentAt: TimeInterval)?

    /// Whether the camera frame with `timestamp` should be sent to the page now.
    func shouldSend(frameTimestamp timestamp: TimeInterval, now: TimeInterval) -> Bool {
        guard timestamp != lastSentTimestamp else { return false }
        guard isSynchronized, let outstanding else { return true }
        return now - outstanding.sentAt >= timeout
    }

    mutating func didSend(frameTimestamp timestamp: TimeInterval, now: TimeInterval) {
        lastSentTimestamp = timestamp
        outstanding = (timestamp, now)
    }

    /// The page drew the last frame it was sent.
    mutating func acknowledge() {
        isSynchronized = true
        if let outstanding { displayedTimestamp = outstanding.timestamp }
        outstanding = nil
    }

    /// Which camera frame to show, given the newest one ARKit has.
    mutating func timestampToDisplay(latest: TimeInterval, now: TimeInterval) -> TimeInterval {
        guard isSynchronized else {
            displayedTimestamp = latest
            return latest
        }
        if let outstanding, now - outstanding.sentAt >= timeout {
            displayedTimestamp = outstanding.timestamp
        }
        return displayedTimestamp ?? latest
    }

    mutating func reset() {
        self = XRFrameSync(timeout: timeout)
    }
}
