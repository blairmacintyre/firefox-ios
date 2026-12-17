// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Chooses, each display refresh, which camera frame to send to the page and which to draw.
///
/// Native sends the page the pose for camera frame N, the page draws with it and posts `onUpdate`, and only
/// then is frame N's image drawn, so virtual content and video match. Pages that never post `onUpdate`
/// (the `dist/webxr.js` polyfill before 2020-05) get every frame and see the newest image, unsynchronized.
/// `onUpdate` names the frame the page drew (its `timestamp`): the polyfill sometimes renders the same data
/// twice, and an unnamed second acknowledgement would be taken for the next frame, putting the video a frame
/// ahead of the graphics. Unnamed acknowledgements are matched to the last frame sent.
/// WebKit puts the page's drawing on screen a little after the page finishes it, so an acknowledged frame can
/// be held back by `displayDelay` before it is drawn.
/// A page that doesn't answer within `timeout` is stalled: it is sent a new frame once per `timeout`, and the
/// newest image is drawn until it answers again, so a slow or broken page can't freeze the camera.
struct XRFrameSync<Frame> {
    private struct Sent {
        let frame: Frame
        let pageTimestamp: Int
        let sentAt: TimeInterval
    }

    private struct Acknowledged {
        let frame: Frame
        let acknowledgedAt: TimeInterval
    }

    /// The most acknowledged frames held back at once, so few ARKit frames stay retained.
    static var maxHeldFrames: Int { 4 }

    /// The `timestamp` the page is given for a frame: ARKit's time in whole milliseconds.
    static func pageTimestamp(_ timestamp: TimeInterval) -> Int {
        Int(timestamp * 1000)
    }

    var timeout: TimeInterval = 0.25
    /// How long after the page acknowledges a frame its camera image is drawn.
    var displayDelay: TimeInterval = 0

    /// Turned on by the first acknowledgement and kept for the rest of the session.
    private(set) var isSynchronized = false
    private(set) var isStalled = false
    private(set) var lastSentTimestamp: TimeInterval?
    /// The frame to draw.
    private(set) var displayed: Frame?
    private var outstanding: Sent?
    private var held: [Acknowledged] = []

    /// Handles ARKit's newest frame: calls `send` if the page should get it now, and returns the frame to draw.
    mutating func update(latest: Frame, timestamp: TimeInterval, now: TimeInterval, send: (Frame) -> Void) -> Frame {
        // Display refreshes don't land exactly on `displayDelay`, so allow a quarter of a 60 Hz refresh early.
        while let first = held.first, now - first.acknowledgedAt >= displayDelay - 0.004 {
            displayed = first.frame
            held.removeFirst()
        }
        let timedOut = outstanding.map { now - $0.sentAt >= timeout } ?? false
        if isSynchronized && timedOut { isStalled = true }
        if !isSynchronized || isStalled || displayed == nil {
            displayed = latest
        }
        let pageIsReady = !isSynchronized || outstanding == nil || timedOut
        if timestamp != lastSentTimestamp && pageIsReady {
            lastSentTimestamp = timestamp
            outstanding = Sent(frame: latest, pageTimestamp: Self.pageTimestamp(timestamp), sentAt: now)
            send(latest)
        }
        return displayed ?? latest
    }

    /// The page drew the frame with `pageTimestamp`, or the last frame it was sent when nil. Returns whether
    /// the frame to draw changed now; with a `displayDelay` it changes in a later `update`.
    @discardableResult
    mutating func acknowledge(pageTimestamp: Int? = nil, now: TimeInterval = 0) -> Bool {
        isSynchronized = true
        isStalled = false
        guard let outstanding,
              pageTimestamp == nil || pageTimestamp == outstanding.pageTimestamp
        else { return false }
        self.outstanding = nil
        guard displayDelay > 0 else {
            displayed = outstanding.frame
            held.removeAll()
            return true
        }
        held.append(Acknowledged(frame: outstanding.frame, acknowledgedAt: now))
        if held.count > Self.maxHeldFrames {
            displayed = held.removeFirst().frame
        }
        return false
    }

    mutating func reset() {
        self = XRFrameSync(timeout: timeout, displayDelay: displayDelay)
    }
}
