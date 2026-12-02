import AppKit
import SwiftUI

@MainActor
final class SetupWindow: NSWindowController, NSWindowDelegate {
    private let model: SetupModel

    init(openAccessibility: @escaping () -> Void) {
        model = SetupModel(openAccessibility: openAccessibility)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 592),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "初始化设置"
        window.minSize = NSSize(width: 500, height: 480)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentViewController = NSHostingController(rootView: SetupView(model: model) { [weak self] in
            self?.close()
        })
        window.center()
    }

    required init?(coder: NSCoder) { nil }

    func present() {
        showWindow(nil)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        model.check()
    }

    func updateAccessibility(_ enabled: Bool) {
        if model.accessibility != enabled { model.accessibility = enabled }
    }

    func cancelLogin() {
        model.cancelLogin()
    }

    func windowWillClose(_ notification: Notification) {
        cancelLogin()
    }
}

@MainActor
private final class SetupModel: ObservableObject {
    enum Operation: String {
        case checking = "正在检查本机配置"
        case installingCLI = "正在安装官方豆包 CLI"
        case login = "正在等候豆包确认"
        case installingSkill = "正在安装全局技能"
    }

    private let skills = DoubaoSkillStore.current
    let openAccessibility: () -> Void
    @Published var accessibility = false
    @Published private(set) var cli: URL?
    @Published private(set) var loginVerified = false
    @Published private(set) var skill: URL?
    @Published private(set) var installationProblem: String?
    @Published private(set) var operation: Operation?
    @Published private(set) var qr: NSImage?
    @Published private(set) var error: String?
    private var job: Task<Void, Never>?

    init(openAccessibility: @escaping () -> Void) {
        self.openAccessibility = openAccessibility
    }

    var isReady: Bool { cli != nil && loginVerified && skill != nil && accessibility }
    var skillPath: String { skills.displayPath(skill ?? skills.destination) }

    func check() {
        run(.checking) {
            self.skill = self.skills.installed()
            self.cli = await DoubaoCLI.locate()
            if let cli = self.cli {
                self.installationProblem = nil
                self.loginVerified = false
                self.loginVerified = try await DoubaoCLI.verifyLogin(cli)
            } else {
                self.loginVerified = false
                self.installationProblem = await DoubaoCLI.installationProblem()
            }
        }
    }

    func installCLI() {
        run(.installingCLI) {
            let cli = try await DoubaoCLI.install()
            self.cli = cli
            self.installationProblem = nil
            self.loginVerified = false
            self.loginVerified = try await DoubaoCLI.verifyLogin(cli)
        }
    }

    func login() {
        guard let cli else { return }
        run(.login) { [self] in
            try await DoubaoCLI.login(cli) { [weak self] data in
                await self?.showQR(data)
            }
            try Task.checkCancellation()
            self.loginVerified = true
        }
    }

    private func showQR(_ data: Data) {
        if job?.isCancelled == false {
            qr = NSImage(data: data)
        }
    }

    func cancelLogin() {
        if operation == .login { job?.cancel() }
    }

    func installSkill() {
        run(.installingSkill) {
            let bundled = Bundle.main.url(forResource: "doubao-work-agent", withExtension: nil)
            self.skill = try self.skills.install(from: bundled)
        }
    }

    private func run(_ operation: Operation, action: @escaping @MainActor () async throws -> Void) {
        guard job == nil else { return }
        self.operation = operation
        error = nil
        job = Task {
            do {
                try await action()
            } catch is CancellationError {
                // Closing the window can cancel an unconfirmed QR login.
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
            qr = nil
            self.operation = nil
            job = nil
        }
    }
}

private struct SetupView: View {
    @ObservedObject var model: SetupModel
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("配置划词和豆包工作").font(.title2.weight(.semibold))
                        Text("安装官方 CLI 和全局技能，并开启划词所需权限。")
                            .foregroundStyle(.secondary)
                    }

                    VStack(spacing: 0) {
                        step("官方豆包 CLI", detail: model.cli != nil ? "已安装" : model.installationProblem ?? "安装本机运行环境",
                             ready: model.cli != nil) {
                            if model.cli == nil {
                                Button("安装 CLI", action: model.installCLI)
                                    .disabled(model.operation != nil || model.installationProblem != nil)
                            }
                        }
                        if model.cli == nil, model.installationProblem?.contains("Node") == true {
                            Link("获取 Node.js", destination: URL(string: "https://nodejs.org/en/download")!)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, 40)
                                .padding(.bottom, 12)
                        }
                        Divider().padding(.horizontal, 14)
                        step("豆包账号", detail: model.loginVerified ? "登录已验证" : "用手机豆包扫码确认",
                             ready: model.loginVerified) {
                            if model.operation == .login {
                                Button("取消扫码", action: model.cancelLogin)
                            } else if !model.loginVerified {
                                Button("扫码登录", action: model.login)
                                    .disabled(model.cli == nil || model.operation != nil)
                            }
                        }
                        if let qr = model.qr {
                            Image(nsImage: qr)
                                .resizable()
                                .interpolation(.none)
                                .scaledToFit()
                                .frame(width: 156, height: 156)
                                .padding(8)
                                .background(.white, in: RoundedRectangle(cornerRadius: 10))
                                .accessibilityLabel("豆包登录二维码")
                                .padding(.bottom, 14)
                        }
                        Divider().padding(.horizontal, 14)
                        step("doubao-work-agent", detail: model.skillPath, ready: model.skill != nil) {
                            if model.skill == nil {
                                Button("安装技能", action: model.installSkill)
                                    .disabled(model.operation != nil)
                            }
                        }
                        Divider().padding(.horizontal, 14)
                        step("辅助功能", detail: model.accessibility ? "划词已获授权" : "在系统设置中允许划词 Base64",
                             ready: model.accessibility) {
                            if !model.accessibility {
                                Button("打开系统设置", action: model.openAccessibility)
                            }
                        }
                    }
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.08))
                    }

                    if let error = model.error {
                        Label(error, systemImage: "exclamationmark.circle")
                            .font(.callout)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
                .padding(24)
            }

            Divider()
            HStack(spacing: 12) {
                if let operation = model.operation {
                    ProgressView().controlSize(.small)
                    Text(operation.rawValue).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button("重新检查", action: model.check)
                    .disabled(model.operation != nil)
                Button(model.isReady ? "完成" : "稍后", action: close)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func step<ButtonContent: View>(_ title: String, detail: String, ready: Bool,
                                          @ViewBuilder button: () -> ButtonContent) -> some View {
        HStack(spacing: 12) {
            Image(systemName: ready ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 16))
                .foregroundStyle(ready ? Color.green : Color.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            button().controlSize(.regular)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
    }
}
