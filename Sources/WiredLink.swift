import Foundation
import SystemConfiguration

struct WiredLink: Equatable {
    let device: String
    let index: UInt32
    let ip: String

    static func campusAddress(_ ip: String) -> Bool {
        var address = in_addr()
        guard inet_pton(AF_INET, ip, &address) == 1 else { return false }
        return ["59.66.", "101.5.", "101.6.", "166.111.", "183.172.", "183.173."]
            .contains { ip.hasPrefix($0) }
    }

    static func current() -> WiredLink? {
        let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
        for interface in interfaces {
            guard SCNetworkInterfaceGetInterfaceType(interface) == kSCNetworkInterfaceTypeEthernet,
                  let name = SCNetworkInterfaceGetBSDName(interface) as String? else { continue }
            let key = "State:/Network/Interface/\(name)/"
            let link = SCDynamicStoreCopyValue(nil, (key + "Link") as CFString) as? [String: Any]
            let network = SCDynamicStoreCopyValue(nil, (key + "IPv4") as CFString) as? [String: Any]
            let index = if_nametoindex(name)
            guard index != 0, link?["Active"] as? Bool == true,
                  let addresses = network?["Addresses"] as? [String],
                  let ip = addresses.first(where: campusAddress) else { continue }
            return WiredLink(device: name, index: index, ip: ip)
        }
        return nil
    }

    func fetch(_ endpoint: Endpoint) throws -> String {
        guard self == Self.current() else { throw PortalError.changed }
        var bytes = [UInt8](repeating: 0, count: 256 * 1024)
        let capacity = bytes.count
        let n = wired_get(endpoint.url(ip: ip), index, ip, endpoint.isDiscovery ? 1 : 0, &bytes, capacity)
        guard n > 0 else { throw PortalError.transport }
        return String(decoding: bytes.prefix(Int(n)), as: UTF8.self)
    }
}
