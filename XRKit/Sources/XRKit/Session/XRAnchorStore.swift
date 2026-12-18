// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Maps the IDs of anchors the page created to the ARKit anchors that track them.
struct XRAnchorStore {
    private var userIDsByARKitID: [UUID: String] = [:]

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

    mutating func removeAll() {
        userIDsByARKitID.removeAll()
    }
}
