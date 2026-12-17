// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// The anchors a page knows about, keyed by the ID the page uses, plus what changed since the last frame.
///
/// Plane and face anchors use their ARKit identifier, image anchors use their reference image name, and
/// anchors the page created use the page's own ID (mapped to the ARKit identifier here).
struct XRAnchorStore {
    typealias Payload = [String: Any]

    private(set) var payloads: [String: Payload] = [:]
    private var order: [String] = []
    private var addedSinceLastFrame: [String] = []
    private var removedSinceLastFrame: [String] = []
    private var userIDsByARKitID: [UUID: String] = [:]

    var count: Int { payloads.count }

    func contains(_ id: String) -> Bool {
        payloads[id] != nil
    }

    // MARK: - Page-created anchor IDs

    func userID(forARKitID arkitID: UUID) -> String? {
        userIDsByARKitID[arkitID]
    }

    func arkitID(forUserID userID: String) -> UUID? {
        userIDsByARKitID.first { $0.value == userID }?.key
    }

    /// Records that ARKit anchor `arkitID` is the page's anchor `userID`. Fails if the page already used that ID.
    @discardableResult
    mutating func mapUserID(_ userID: String, toARKitID arkitID: UUID) -> Bool {
        guard !userID.isEmpty, self.arkitID(forUserID: userID) == nil else { return false }
        userIDsByARKitID[arkitID] = userID
        return true
    }

    mutating func unmapARKitID(_ arkitID: UUID) {
        userIDsByARKitID[arkitID] = nil
    }

    mutating func removeAllUserIDs() {
        userIDsByARKitID.removeAll()
    }

    // MARK: - Anchor payloads

    mutating func add(id: String, payload: Payload) {
        if payloads[id] == nil { order.append(id) }
        payloads[id] = payload
        removedSinceLastFrame.removeAll { $0 == id }
        if !addedSinceLastFrame.contains(id) { addedSinceLastFrame.append(id) }
    }

    /// Replaces the payload of an anchor the page already knows about. Unknown IDs are ignored.
    mutating func update(id: String, payload: Payload) {
        guard payloads[id] != nil else { return }
        payloads[id] = payload
    }

    @discardableResult
    mutating func remove(id: String) -> Bool {
        guard payloads.removeValue(forKey: id) != nil else { return false }
        order.removeAll { $0 == id }
        let wasAddedThisFrame = addedSinceLastFrame.contains(id)
        addedSinceLastFrame.removeAll { $0 == id }
        if !wasAddedThisFrame { removedSinceLastFrame.append(id) }
        return true
    }

    /// All current payloads, in the order the anchors were added, optionally filtered.
    func currentPayloads(where isIncluded: (String, Payload) -> Bool = { _, _ in true }) -> [Payload] {
        order.compactMap { id in payloads[id].flatMap { isIncluded(id, $0) ? $0 : nil } }
    }

    /// The anchors added and removed since the previous call, then starts a new frame.
    mutating func takeFrameChanges() -> (added: [Payload], removed: [String]) {
        let added = addedSinceLastFrame.compactMap { payloads[$0] }
        let removed = removedSinceLastFrame
        addedSinceLastFrame.removeAll()
        removedSinceLastFrame.removeAll()
        return (added, removed)
    }

    mutating func removeAll() {
        for id in order { remove(id: id) }
        userIDsByARKitID.removeAll()
    }
}
