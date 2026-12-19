import Foundation

enum Endpoint {
    case status, discovery, page(String), challenge(String), login([String: String])

    var isDiscovery: Bool {
        if case .discovery = self { return true }
        return false
    }

    func url(ip: String) -> String {
        let base = "https://auth4.tsinghua.edu.cn/"
        let path: String
        var params: [String: String]
        switch self {
        case .discovery:
            // Only probe for a numeric access controller ID. No user data,
            // no redirects, and never use a host suggested by the response.
            return "http://login.tsinghua.edu.cn/index_1.html"
        case .page(let id):
            path = "srun_portal_pc"
            params = ["ac_id": id, "theme": "pro"]
        case .status:
            path = "cgi-bin/rad_user_info"
            params = [:]
        case .challenge(let user):
            path = "cgi-bin/get_challenge"
            params = ["username": user, "ip": ip]
        case .login(let fields):
            path = "cgi-bin/srun_portal"
            params = fields
        }
        if path.hasPrefix("cgi-bin/") {
            params["callback"] = "tunet"
            params["_"] = String(Int(Date().timeIntervalSince1970 * 1000))
        }
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let query = params.map { key, value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: safe) ?? "")
        }.joined(separator: "&")
        return base + path + "?" + query
    }
}

enum PortalError: String, Error {
    case transport = "暂时连不上清华认证服务器"
    case invalid = "认证页面返回了无法识别的内容"
    case changed = "有线连接已变化"
    case mismatch = "认证页面的地址与有线地址不一致，已跳过"
    case missingID = "未识别接入点，请在设置中填写备用 ac_id 后重试"
    case keychain = "无法读取钥匙串，请解锁后重试或更新账号"
    case rejected = "认证被拒，已暂停。请检查账号、密码或在线设备数"
    case unconfirmed = "已提交，暂未确认上线。可稍后手动检查"
}

enum LoginResult { case alreadyOnline, connected }

struct Portal {
    let ip: String
    let request: (Endpoint) throws -> String
    var fallbackID: String? = UserDefaults.standard.string(forKey: "fallbackACID")
    var pause: (TimeInterval) -> Void = Thread.sleep(forTimeInterval:)

    private func json(_ endpoint: Endpoint) throws -> [String: Any] {
        var body = try request(endpoint).trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasSuffix(";") { body.removeLast() }
        if body.hasPrefix("tunet("), body.hasSuffix(")") {
            body = String(body.dropFirst(6).dropLast())
        }
        guard let result = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]
        else { throw PortalError.invalid }
        return result
    }

    func online() throws -> Bool {
        let response = try json(.status)
        switch response["error"] as? String {
        case "ok":
            guard response["online_ip"] as? String == ip else { throw PortalError.mismatch }
            return true
        case "not_online_error": return false
        default: throw PortalError.invalid
        }
    }

    private func capture(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    static func validID(_ value: String) -> Bool {
        (1...6).contains(value.utf8.count) && value.first != "0" && value.utf8.allSatisfy { (48...57).contains($0) }
    }

    func controllerID() -> String? {
        let page = (try? request(.discovery)) ?? ""
        for pattern in [#"[?&]ac_id=([1-9][0-9]{0,5})\b"#, #"/index_([1-9][0-9]{0,5})\.html"#] {
            if let id = capture(pattern, in: page), id != "1" { return id }
        }
        // The generic index page can return a placeholder. Only fall back
        // to a numeric ID configured on this Mac.
        guard let fallbackID, Self.validID(fallbackID) else { return nil }
        return fallbackID
    }

    func verifyAddress(acID: String) throws {
        let page = try request(.page(acID))
        guard let observed = capture(#"(?m)^\s*ip\s*:\s*"([0-9.]+)""#, in: page) else {
            throw PortalError.invalid
        }
        guard observed == ip else { throw PortalError.mismatch }
    }

    func connect(credentials: () throws -> Credentials) throws -> LoginResult {
        if try online() { return .alreadyOnline }
        guard let acID = controllerID() else { throw PortalError.missingID }
        try verifyAddress(acID: acID)
        let account = try credentials()
        let challenge = try json(.challenge(account.username))
        guard (challenge["res"] as? String ?? challenge["error"] as? String) == "ok",
              let token = challenge["challenge"] as? String, !token.isEmpty else {
            throw PortalError.invalid
        }
        if let observed = challenge["client_ip"] as? String, observed != ip {
            throw PortalError.mismatch
        }
        let params = try SRun.parameters(account, ip: ip, acID: acID, token: token)
        // Once a login might have reached the server, only retry status
        // checks. Replaying a bad password could lock the account.
        let reply = try? json(.login(params))
        let result = reply?["error"] as? String ?? reply?["res"] as? String
        if let result, result != "ok", result != "ip_already_online_error" {
            throw PortalError.rejected
        }
        for delay in [1.0, 2.0, 3.0] {
            pause(delay)
            if (try? online()) == true { return .connected }
        }
        throw PortalError.unconfirmed
    }
}
