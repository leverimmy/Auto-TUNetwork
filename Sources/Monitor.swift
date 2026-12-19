import AppKit
import SystemConfiguration

struct ConnectionState {
    private(set) var link: WiredLink?

    mutating func changed(to current: WiredLink?, force: Bool) -> Bool {
        guard current != link || force else { return false }
        link = current
        return true
    }
}

@MainActor
final class Monitor: ObservableObject {
    @Published private(set) var configured = UserDefaults.standard.bool(forKey: "configured")
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: "enabled")
    @Published private(set) var status = "尚未启用自动登录"
    @Published private(set) var busy = false
    @Published private(set) var problem = false
    var statusChanged: (() -> Void)?

    private var connection = ConnectionState()
    private var store: SCDynamicStore?
    private var task: Task<Void, Never>?

    func start() {
        var context = SCDynamicStoreContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                            retain: nil, release: nil, copyDescription: nil)
        store = SCDynamicStoreCreate(nil, "Auto-TUNetwork" as CFString, { _, _, pointer in
            guard let pointer else { return }
            let monitor = Unmanaged<Monitor>.fromOpaque(pointer).takeUnretainedValue()
            Task { @MainActor in monitor.refresh() }
        }, &context)
        let patterns = ["State:/Network/Interface/[^/]+/(Link|IPv4)"]
        if let store,
           SCDynamicStoreSetNotificationKeys(store, nil, patterns as CFArray),
           SCDynamicStoreSetDispatchQueue(store, .main) {
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.refresh(force: self?.busy == false) }
            }
        } else {
            // Preserve plug/unplug detection if event registration fails.
            Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
        }
        if configured && !enabled { report("自动登录已暂停") }
        refresh(force: true)
    }

    func save(_ credentials: Credentials) throws {
        try Keychain.save(credentials)
        configured = true
        UserDefaults.standard.set(true, forKey: "configured")
        setEnabled(true)
    }

    func forget() throws {
        setEnabled(false)
        try Keychain.remove()
        configured = false
        UserDefaults.standard.removeObject(forKey: "configured")
        report("已删除保存的账号和密码")
    }

    func setEnabled(_ value: Bool) {
        enabled = value && configured
        UserDefaults.standard.set(enabled, forKey: "enabled")
        if enabled {
            refresh(force: true)
        } else {
            task?.cancel()
            report("自动登录已暂停")
        }
    }

    private func report(_ message: String, busy: Bool = false, problem: Bool = false) {
        self.status = message
        self.busy = busy
        self.problem = problem
        statusChanged?()
    }

    func refresh(force: Bool = false) {
        guard enabled, connection.changed(to: WiredLink.current(), force: force) else { return }
        task?.cancel()
        guard let link = connection.link else {
            report("等待接入清华有线网")
            return
        }
        report("正在检查有线网络（\(link.device)）", busy: true)
        task = Task.detached(priority: .utility) { [weak self] in
            let portal = Portal(ip: link.ip) { endpoint in
                try Task.checkCancellation()
                return try link.fetch(endpoint)
            }
            // Allow DHCP and DNS to settle. Only retry a transport failure
            // before submitting credentials, never a rejected login.
            for delay in [1, 3, 8, 20] {
                try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
                guard !Task.isCancelled else { return }
                do {
                    let result = try portal.connect {
                        try Task.checkCancellation()
                        return try Keychain.load()
                    }
                    await self?.finish(result == .alreadyOnline ? "有线网已在线" : "有线网登录成功")
                    return
                } catch PortalError.transport where delay < 20 {
                    continue
                } catch {
                    let failure = error as? PortalError ?? .invalid
                    await self?.finish(failure.rawValue, error: failure)
                    return
                }
            }
        }
    }

    private func finish(_ message: String, error: PortalError? = nil) {
        guard !Task.isCancelled else { return }
        if error == .rejected { setEnabled(false) }
        report(message, problem: error != nil)
    }
}
