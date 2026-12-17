// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Chooses, each display refresh, which camera frame to send to the page and which to draw.
///
/// Native sends the page the pose for camera frame N, the page draws with it and posts `onUpdate`, and only
/// then is frame N's image drawn, so virtual content and video match. Pages that never post `onUpdate`
/// (the `dist/webxr.js` polyfill before 2020-05) get every frame and see the newest image, unsynchronized.
/// A page that doesn't answer within `timeout` is stalled: it is sent a new frame once per `timeout`, and the
/// newest image is drawn until it answers again, so a slow or broken page can't freeze the camera.
struct XRFrameSync<Frame> {
    private struct Sent {
        let frame: Frame
        let sentAt: TimeInterval
    }

    var timeout: TimeInterval = 0.25

    /// Turned on by the first acknowledgement and kept for the rest of the session.
    private(set) var isSynchronized = false
    private(set) var isStalled = false
    private(set) var lastSentTimestamp: TimeInterval?
    /// The frame to draw.
    private(set) var displayed: Frame?
    private var outstanding: Sent?

    /// Handles ARKit's newest frame: calls `send` if the page should get it now, and returns the frame to draw.
    mutating func update(latest: Frame, timestamp: TimeInterval, now: TimeInterval, send: (Frame) -> Void) -> Frame {
        let timedOut = outstanding.map { now - $0.sentAt >= timeout } ?? false
        if isSynchronized && timedOut { isStalled = true }
        if !isSynchronized || isStalled || displayed == nil {
            displayed = latest
        }
        let pageIsReady = !isSynchronized || outstanding == nil || timedOut
        if timestamp != lastSentTimestamp && pageIsReady {
            lastSentTimestamp = timestamp
            outstanding = Sent(frame: latest, sentAt: now)
            send(latest)
        }
        return displayed ?? latest
    }

    /// The page drew the last frame it was sent.
    mutating func acknowledge() {
        isSynchronized = true
        isStalled = false
        if let outstanding { displayed = outstanding.frame }
        outstanding = nil
    }

    mutating func reset() {
        self = XRFrameSync(timeout: timeout)
    }
}
