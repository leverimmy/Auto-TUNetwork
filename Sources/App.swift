import AppKit
import SwiftUI

@main
@MainActor
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let monitor = Monitor()
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let statusLine = NSMenuItem()
    private let check = NSMenuItem(title: "立即检查", action: #selector(checkNow), keyEquivalent: "")
    private var window: NSWindow?

    static func main() {
        if CommandLine.arguments.contains("--check") {
            // Read-only CLI for checking routing and portal compatibility.
            guard let link = WiredLink.current() else {
                print("未检测到清华有线网")
                exit(2)
            }
            let portal = Portal(ip: link.ip, request: link.fetch)
            do {
                let online = try portal.online()
                let id = portal.controllerID()
                try portal.verifyAddress(acID: id ?? "1")
                print("\(link.device) · \(online ? "已在线" : "未认证") · 接入点\(id == nil ? "未识别" : "已识别") · 有线地址匹配")
                return
            } catch {
                print((error as? PortalError ?? .invalid).rawValue)
                exit(1)
            }
        }
        let application = NSApplication.shared
        let delegate = App()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A menu-bar app has no default Edit menu for keyboard shortcuts.
        let mainMenu = NSMenu()
        let edit = NSMenu(title: "编辑")
        mainMenu.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edit
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = mainMenu

        let menu = NSMenu()
        menu.addItem(statusLine)
        menu.addItem(.separator())
        menu.addItem(check)
        check.target = self
        menu.addItem(withTitle: "设置…", action: #selector(settings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 Auto-TUNetwork", action: #selector(NSApp.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        monitor.statusChanged = { [weak self] in self?.updateMenu() }
        monitor.start()
        updateMenu()
        if !monitor.configured { settings() }
    }

    private func updateMenu() {
        let icon = monitor.problem ? "exclamationmark.triangle" : "cable.connector.horizontal"
        item.button?.image = NSImage(systemSymbolName: icon, accessibilityDescription: "清华有线网")
            ?? NSImage(systemSymbolName: "network", accessibilityDescription: "清华有线网")
        item.button?.toolTip = "Auto-TUNetwork · " + monitor.status
        statusLine.title = monitor.status
        check.isHidden = !monitor.enabled || monitor.busy
    }

    @objc private func checkNow() { monitor.refresh(force: true) }

    @objc private func settings() {
        if window == nil {
            let controller = NSHostingController(rootView: SettingsView(monitor: monitor))
            let panel = NSWindow(contentViewController: controller)
            panel.styleMask = [.titled, .closable]
            panel.title = "Auto-TUNetwork"
            panel.setContentSize(controller.view.fittingSize)
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            panel.center()
            window = panel
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settings()
        return true
    }

    func windowWillClose(_ notification: Notification) { window = nil }
}
