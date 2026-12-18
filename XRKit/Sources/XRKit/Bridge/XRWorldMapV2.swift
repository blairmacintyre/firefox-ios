// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import ARKit

/// Encodes ARKit world maps and their mapping status for the page.
enum XRWorldMapping {
    static func name(of status: ARFrame.WorldMappingStatus) -> String {
        switch status {
        case .limited: return "limited"
        case .extending: return "extending"
        case .mapped: return "mapped"
        default: return "not-available"
        }
    }

    static func encode(_ map: ARWorldMap) throws -> Data {
        try NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true)
    }

    static func decode(_ data: Data) -> ARWorldMap? {
        try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data)
    }
}

extension XRPageSession {
    func handleWorldMapMessage(_ type: String, fields: [String: Any], id: Int?) {
        guard isActive else { return replyError(id, name: "InvalidStateError", message: "No session is running") }
        guard enabledFeatures.contains(XRProtocolV2.worldMapFeature) else {
            return replyError(id, name: "NotSupportedError", message: "World maps are not enabled for this session")
        }
        switch type {
        case "getWorldMap":
            getWorldMap(id: id)
        case "loadWorldMap":
            loadWorldMap(fields, id: id)
        case "persistAnchor":
            guard let anchorID = fields["anchorId"] as? String, let handle = controller.persistAnchor(id: anchorID) else {
                return replyError(id, name: "InvalidStateError", message: "The anchor is no longer tracked")
            }
            reply(id, result: ["handle": handle.uuidString])
        case "restoreAnchor":
            guard let text = fields["handle"] as? String, let handle = UUID(uuidString: text) else {
                return replyError(id, name: "InvalidStateError", message: "Unknown persistent anchor")
            }
            let anchorID = UUID().uuidString
            guard controller.restoreAnchor(handle: handle, id: anchorID) else {
                return replyError(id, name: "InvalidStateError", message: "Unknown persistent anchor")
            }
            reply(id, result: ["anchorId": anchorID])
        case "deletePersistentAnchor":
            guard let text = fields["handle"] as? String, let handle = UUID(uuidString: text),
                  controller.persistentAnchorIDs.contains(handle) else {
                return replyError(id, name: "InvalidStateError", message: "Unknown persistent anchor")
            }
            controller.deletePersistentAnchor(handle: handle)
            reply(id, result: [:])
        default:
            break
        }
    }

    private func getWorldMap(id: Int?) {
        controller.session.getCurrentWorldMap { [weak self] map, error in
            let data = map.flatMap { try? XRWorldMapping.encode($0) }
            let anchorIDs = map?.anchors.map(\.identifier) ?? []
            let failure = error?.localizedDescription
            Task { @MainActor [weak self] in
                guard let self, self.isActive else { return }
                guard let data else {
                    let message = failure ?? "The world map could not be saved"
                    return self.replyError(id, name: "InvalidStateError", message: message)
                }
                let persistent = self.controller.persistentAnchorIDs
                self.reply(id, result: [
                    "data": data.base64EncodedString(),
                    "anchors": anchorIDs.filter(persistent.contains).map(\.uuidString)
                ])
            }
        }
    }

    private func loadWorldMap(_ fields: [String: Any], id: Int?) {
        guard let text = fields["data"] as? String, let data = Data(base64Encoded: text),
              let map = XRWorldMapping.decode(data) else {
            return replyError(id, name: "TypeError", message: "The data is not an ARKit world map")
        }
        let restored = controller.load(map)
        reply(id, result: ["anchors": restored.map(\.uuidString)])
    }
}
