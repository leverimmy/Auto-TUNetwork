import ServiceManagement
import SwiftUI

// Use the property wrapper directly. The standalone Command Line Tools SDK
// can declare the newer State macro without shipping its compiler plugin.
private typealias FieldState<Value> = SwiftUI.State<Value>

struct SettingsView: View {
    @ObservedObject var monitor: Monitor
    @FieldState private var username = ""
    @FieldState private var password = ""
    @FieldState private var editing = false
    @FieldState private var confirmRemoval = false
    @FieldState private var launchAtLogin = true
    @FieldState private var message = ""
    @FieldState private var needsApproval = false
    @AppStorage("fallbackACID") private var fallbackID = ""

    private var showFields: Bool { !monitor.configured || editing }
    private var account: String { username.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "cable.connector.horizontal")
                    .font(.system(size: 25, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(.purple.gradient, in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 4) {
                    Text("清华有线网自动登录").font(.title2.bold())
                    Text(monitor.status)
                        .foregroundStyle(monitor.problem ? Color.orange : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if monitor.busy { ProgressView().controlSize(.small) }
            }
            Divider()
            if showFields {
                VStack(alignment: .leading, spacing: 9) {
                    TextField("校园网用户名（非学号或工号）", text: $username)
                        .textContentType(.username)
                    SecureField("校园网密码", text: $password)
                        .textContentType(.password)
                    Text("填写有线网认证页使用的账号和密码。两者都会保存在这台 Mac 的钥匙串中。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
            } else {
                Toggle("接入清华有线网时自动登录", isOn: Binding(
                    get: { monitor.enabled }, set: { monitor.setEnabled($0) }
                )).toggleStyle(.switch)
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("备用接入点编号")
                    TextField("ac_id（可选）", text: Binding(get: { fallbackID }, set: {
                        if $0.isEmpty || Portal.validID($0) { fallbackID = $0 }
                    }))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 130)
                }
                Toggle("登录 Mac 时启动", isOn: Binding(get: { launchAtLogin }, set: {
                    launchAtLogin = $0
                    if monitor.configured { updateStartup($0) }
                }))
                Text("只在需要认证时连接校内外网络。不会更改 Wi-Fi 设置。")
                    .font(.callout).foregroundStyle(.secondary)
                if !message.isEmpty {
                    Text(message).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                if needsApproval {
                    Button("打开系统登录项设置") { SMAppService.openSystemSettingsLoginItems() }
                }
            }
            Divider()
            HStack {
                if showFields {
                    if monitor.configured {
                        Button("取消") { clearFields() }
                    }
                    Spacer()
                    Button("保存并启用", action: save)
                        .disabled(account.isEmpty || password.isEmpty || monitor.busy)
                        .keyboardShortcut(.defaultAction)
                        .controlSize(.large)
                } else {
                    Button("忘记账号", role: .destructive) { confirmRemoval = true }
                    Button("修改账号") { editing = true }.disabled(monitor.busy)
                    Spacer()
                    Button("立即检查") { monitor.refresh(force: true) }
                        .disabled(!monitor.enabled || monitor.busy)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .frame(width: 360, alignment: .leading)
        .padding(24)
        .fixedSize()
        .onAppear {
            needsApproval = SMAppService.mainApp.status == .requiresApproval
            launchAtLogin = !monitor.configured || SMAppService.mainApp.status == .enabled
        }
        .alert("删除钥匙串中保存的校园网账号和密码？", isPresented: $confirmRemoval) {
            Button("取消", role: .cancel) {}
            Button("删除并停用", role: .destructive) {
                do {
                    try monitor.forget()
                    updateStartup(false)
                    clearFields()
                } catch { message = "钥匙串删除失败，请解锁后重试。" }
            }
        }
    }

    private func clearFields() {
        password = ""
        username = ""
        editing = false
    }

    private func save() {
        do {
            try monitor.save(Credentials(username: account, password: password))
            clearFields()
            updateStartup(launchAtLogin)
        } catch {
            password = ""
            message = "钥匙串保存失败，请解锁后重试。"
        }
    }

    private func updateStartup(_ enabled: Bool) {
        let service = SMAppService.mainApp
        message = ""
        do {
            if enabled && (service.status == .notRegistered || service.status == .notFound) {
                try service.register()
            }
            if !enabled && (service.status == .enabled || service.status == .requiresApproval) {
                try service.unregister()
            }
        } catch {
            message = "登录项设置失败，可在系统设置中手动调整。"
        }
        launchAtLogin = service.status == .enabled
        needsApproval = service.status == .requiresApproval || !message.isEmpty || enabled != launchAtLogin
        if service.status == .requiresApproval || (enabled && !launchAtLogin && message.isEmpty) {
            message = "请在系统设置中允许 Auto-TUNetwork 随登录启动。"
        }
    }
}
