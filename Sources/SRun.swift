import CryptoKit
import Foundation

struct Credentials: Codable {
    let username: String
    let password: String
}

// Match the account login format of the campus portal's pro theme.
enum SRun {
    private static func hex(_ bytes: some Sequence<UInt8>) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func words(_ string: String) -> [UInt32] {
        // Portal.js packs four JavaScript charCodeAt values into each word.
        let units = string.utf16
        var result = [UInt32](repeating: 0, count: (units.count + 3) / 4)
        for (i, unit) in units.enumerated() {
            result[i / 4] |= UInt32(unit) << ((i % 4) * 8)
        }
        return result
    }

    private static func encode(_ json: String, token: String) -> String {
        var data = words(json)
        data.append(UInt32(json.utf16.count))
        let key = words(token) + [0, 0, 0, 0]
        var sum: UInt32 = 0
        var previous = data[data.count - 1]
        for _ in 0..<(6 + 52 / data.count) {
            sum &+= 0x9e3779b9
            let offset = Int((sum >> 2) & 3)
            for i in data.indices {
                let next = data[(i + 1) % data.count]
                let a = (previous >> 5) ^ (next << 2)
                let b = (next >> 3) ^ (previous << 4) ^ sum ^ next
                let c = key[(i & 3) ^ offset] ^ previous
                data[i] &+= a &+ b &+ c
                previous = data[i]
            }
        }
        let base64 = data.map(\.littleEndian).withUnsafeBytes { Data($0).base64EncodedData() }
        let standard = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".utf8
        let portal = "LVoJPiCN2R8G90yg+hmFHuacZ1OWMnrsSTXkYpUq/3dlbfKwv6xztjI7DeBE45QA".utf8
        let alphabet = Dictionary(uniqueKeysWithValues: zip(standard, portal))
        return "{SRBX1}" + String(decoding: base64.map { alphabet[$0] ?? $0 }, as: UTF8.self)
    }

    static func parameters(_ credentials: Credentials, ip: String, acID: String, token: String) throws -> [String: String] {
        let user = credentials.username
        let password = credentials.password
        let md5 = hex(HMAC<Insecure.MD5>.authenticationCode(
            for: Data(password.utf8), using: SymmetricKey(data: Data(token.utf8))))
        // JSON.stringify preserves insertion order. Quote the values with a
        // JSON encoder so punctuation in a password doesn't change the fields.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let fields = [("username", user), ("password", password), ("ip", ip),
                      ("acid", acID), ("enc_ver", "srun_bx1")]
        let json = try fields.map { name, value in
            "\"\(name)\":" + String(decoding: try encoder.encode(value), as: UTF8.self)
        }.joined(separator: ",")
        let info = encode("{" + json + "}", token: token)
        let payload = [user, md5, acID, ip, "200", "1", info].map { token + $0 }.joined()
        let checksum = hex(Insecure.SHA1.hash(data: Data(payload.utf8)))
        return [
            "action": "login", "username": user, "password": "{MD5}" + md5,
            "os": "Mac OS X", "name": "Macintosh", "double_stack": "0",
            "chksum": checksum, "info": info, "ac_id": acID, "ip": ip, "n": "200", "type": "1"
        ]
    }
}
