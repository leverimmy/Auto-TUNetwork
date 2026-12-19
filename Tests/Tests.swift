import Foundation

// All credentials, addresses and server responses in these tests are fixtures.
// There is no network access or Keychain I/O.
@main
struct Tests {
    static let ip = "192.0.2.8"
    static let account = Credentials(username: "example", password: #"a+b/?"\&X"#)
    static let token = String(repeating: "0123456789abcdef", count: 4)
    static let online = #"tunet({"error":"ok","online_ip":"192.0.2.8"});"#
    static let offline = #"{"error":"not_online_error"}"#
    static let page = "var CONFIG = {\n  ip     : \"192.0.2.8\",\n};"
    static var count = 0

    static func check(_ value: Bool, _ name: String) {
        if !value { print("FAIL \(name)"); exit(1) }
        count += 1
    }

    static func expect(_ error: PortalError, _ name: String, _ run: () throws -> Void) {
        do { try run(); check(false, name) }
        catch let actual as PortalError { check(actual == error, name) }
        catch { check(false, name) }
    }

    static func main() throws {
        check(WiredLink.campusAddress("59.66.0.1"), "wired campus range")
        for other in ["192.168.1.6", "169.254.1.2", "59.660.1.2", "59.66.1.999", "::1", "8.8.8.8"] {
            check(!WiredLink.campusAddress(other), "non-campus range \(other)")
        }
        let link = WiredLink(device: "en42", index: 9, ip: ip)
        var state = ConnectionState()
        check(!state.changed(to: nil, force: false), "Wi-Fi alone")
        check(state.changed(to: link, force: false), "plug in")
        check(!state.changed(to: link, force: false), "ignore Wi-Fi changes and duplicate events")
        check(state.changed(to: link, force: true), "wake")
        check(state.changed(to: nil, force: false), "unplug")
        check(state.changed(to: link, force: false), "reconnect with same address")
        check(state.changed(to: WiredLink(device: "en42", index: 9, ip: "192.0.2.10"), force: false), "DHCP change")

        // Fixed reference values from an independent JavaScript calculation,
        // including JSON quoting and a nonstandard Base64 alphabet.
        let fields = try SRun.parameters(account, ip: ip, acID: "42", token: token)
        check(fields["password"] == "{MD5}63aec0f05e0db8076fb351b9e9c96611", "password response")
        check(fields["chksum"] == "abe52e02951238633f7656bb33b1cfb71009e2d0", "SRBX1 and checksum")
        let url = Endpoint.login(fields).url(ip: ip)
        check(url.hasPrefix("https://auth4.tsinghua.edu.cn/cgi-bin/srun_portal?"), "fixed login origin")
        check(!url.contains(account.password) && !url.contains("+") && url.contains("%2B"), "query quoting")
        check(Endpoint.discovery.url(ip: ip) == "http://login.tsinghua.edu.cn/index_1.html", "anonymous discovery")
        for (body, expected) in [("Location: https://auth4.tsinghua.edu.cn/index_302.html", "302"),
                                 ("index_1.html?ac_id=18&theme=pro", "18"),
                                 ("?ac_id=1", "42"), ("?ac_id=xyz", "42")] {
            let portal = Portal(ip: ip, request: { _ in body }, fallbackID: "42")
            check(portal.controllerID() == expected, "controller \(body)")
        }

        for fallback in [nil, "", "0", "1&ip=1", "1234567", "a", " 42"] {
            let portal = Portal(ip: ip, request: { endpoint in
                if case .status = endpoint { return offline }
                if case .discovery = endpoint { return "Location: /index_1.html" }
                fatalError("No further requests without an access controller")
            }, fallbackID: fallback)
            expect(.missingID, "invalid or absent fallback") {
                _ = try portal.connect { fatalError("No credentials without an access controller") }
            }
        }

        let existing = Portal(ip: ip, request: { endpoint in
            guard case .status = endpoint else { fatalError("Extra network request") }
            return online
        })
        let skip = try existing.connect { fatalError("Keychain read for online user") }
        check(skip == .alreadyOnline, "online skip")
        for (reply, error) in [("<html>unrelated</html>", PortalError.invalid),
                               (#"{"error":"unknown"}"#, .invalid),
                               (#"{"error":"ok","online_ip":"198.51.100.9"}"#, .mismatch)] {
            expect(error, "unknown status or wrong IP") {
                _ = try Portal(ip: ip, request: { _ in reply }).connect { fatalError("Unexpected keychain read") }
            }
        }
        expect(.mismatch, "wrong IP before credentials") {
            let portal = Portal(ip: ip, request: { endpoint in
                if case .status = endpoint { return offline }
                return " ip: \"198.51.100.9\""
            }, fallbackID: "42")
            _ = try portal.connect { fatalError("Wrong IP should skip keychain") }
        }

        for mode in ["success", "refused", "timeout", "recovered", "wrong_challenge_ip", "malformed"] {
            var submits = 0, statusChecks = 0, reads = 0
            let portal = Portal(ip: ip, request: { endpoint in
                switch endpoint {
                case .status:
                    statusChecks += 1
                    return statusChecks >= 3 && mode != "timeout" ? online : offline
                case .discovery: throw PortalError.transport
                case .page(let id):
                    check(id == "42", "fallback AC")
                    return page
                case .challenge(let user):
                    check(user == account.username, "challenge user")
                    if mode == "malformed" { return "{}" }
                    let observed = mode == "wrong_challenge_ip" ? "198.51.100.9" : ip
                    return #"tunet({"res":"ok","challenge":"\#(token)","client_ip":"\#(observed)"})"#
                case .login(let params):
                    submits += 1
                    check(params == fields, "full login payload")
                    if mode == "timeout" || mode == "recovered" { throw PortalError.transport }
                    return mode == "refused" ? #"{"error":"login_error"}"# : #"{"error":"ok"}"#
                }
            }, fallbackID: "42", pause: { _ in })
            func connect() throws -> LoginResult {
                try portal.connect { reads += 1; return account }
            }
            switch mode {
            case "wrong_challenge_ip": expect(.mismatch, mode) { _ = try connect() }
            case "malformed": expect(.invalid, mode) { _ = try connect() }
            case "refused": expect(.rejected, mode) { _ = try connect() }
            case "timeout": expect(.unconfirmed, mode) { _ = try connect() }
            default: check(try connect() == .connected, "confirmed login")
            }
            check(reads == 1, "read credentials once")
            check(submits == (["wrong_challenge_ip", "malformed"].contains(mode) ? 0 : 1), "no repeated login")
        }
        print("Passed \(count) checks")
    }
}
