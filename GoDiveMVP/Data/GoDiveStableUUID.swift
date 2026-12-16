import CryptoKit
import Foundation

/// RFC 4122 name-based ids so every device picks the same catalog row for one reference.
nonisolated enum GoDiveStableUUID: Sendable {

    /// Namespace for official dive sites created from a catalog reference id.
    nonisolated static let diveSiteNamespace = UUID(uuidString: "7F3C1A2E-6B54-4D8E-9C10-2A6E5B8D4F71")!

    nonisolated static func diveSiteID(referenceID: String) -> UUID {
        uuidVersion5(namespace: diveSiteNamespace, name: "godive-dive-site:\(referenceID)")
    }

    /// SHA-1 name UUID (version 5). Namespace bytes follow the UUID string order.
    nonisolated static func uuidVersion5(namespace: UUID, name: String) -> UUID {
        var data = Data(rfc4122Bytes(of: namespace))
        data.append(Data(name.utf8))
        let digest = Array(Insecure.SHA1.hash(data: data))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    private nonisolated static func rfc4122Bytes(of uuid: UUID) -> [UInt8] {
        let hex = uuid.uuidString.replacingOccurrences(of: "-", with: "")
        var bytes: [UInt8] = []
        bytes.reserveCapacity(16)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            let byte = UInt8(hex[index..<next], radix: 16) ?? 0
            bytes.append(byte)
            index = next
        }
        return bytes
    }
}
