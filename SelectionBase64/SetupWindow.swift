import AppKit
import SwiftUI

@MainActor
final class SetupWindow: NSWindowController, NSWindowDelegate {
    private let model: SetupModel

    init(skills: DoubaoSkillStore, level: AssignmentLevel, openAccessibility: @escaping () -> Void,
         checkForWork: @escaping () -> Void) {
        model = SetupModel(skills: skills, level: level, openAccessibility: openAccessibility)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: level == .low ? 370 : 592),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "逗包上班 · 配置检查"
        window.minSize = NSSize(width: 500, height: level == .low ? 330 : 480)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentViewController = NSHostingController(rootView: SetupView(model: model, checkForWork: checkForWork) { [weak self] in
            self?.close()
        })
        window.center()
    }

    required init?(coder: NSCoder) { nil }

    var isReady: Bool { model.isReady }
    var didConfigure: Bool { model.configuration != nil }
    var isBusy: Bool { model.operation != nil }
    var isChecking: Bool { model.operation == .checking }

    func check(completion: @escaping (Bool) -> Void) {
        model.check(completion: completion)
    }

    func present(monitoringFailed: Bool = false) {
        if monitoringFailed {
            model.reportMonitoringFailure()
        }
        showWindow(nil)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func updateAccessibility(_ enabled: Bool) {
        if model.accessibility != enabled { model.accessibility = enabled }
    }

    func cancelPendingCheckOrLogin() {
        model.cancelPendingCheckOrLogin()
    }

    func windowWillClose(_ notification: Notification) {
        cancelPendingCheckOrLogin()
    }
}

@MainActor
private final class SetupModel: ObservableObject {
    enum Operation: String {
        case checking = "正在检查本机配置"
        case installingCLI = "正在安装官方豆包 CLI"
        case login = "正在等候豆包确认"
    }

    private let skills: DoubaoSkillStore
    let level: AssignmentLevel
    let openAccessibility: () -> Void
    @Published var accessibility = false
    @Published private(set) var cli: URL?
    @Published private(set) var loginVerified = false
    @Published private(set) var configuration: URL?
    @Published private(set) var installationProblem: String?
    @Published private(set) var operation: Operation?
    @Published private(set) var qr: NSImage?
    @Published private(set) var error: String?
    private var job: Task<Void, Never>?

    init(skills: DoubaoSkillStore, level: AssignmentLevel, openAccessibility: @escaping () -> Void) {
        self.skills = skills
        self.level = level
        self.openAccessibility = openAccessibility
    }

    var isReady: Bool { configuration != nil && accessibility }
    var configurationDetail: String {
        switch (level, configuration) {
        case (.low, .some(let file)):
            return "\(skills.displayPath(file)) · 链接规则已就绪"
        case (.low, .none):
            return "辅助功能通过后，写入飞书文档链接的 Base64 规则。"
        case (.medium, .some(let skill)):
            return "\(skills.displayPath(skill)) · AGENTS.md 已就绪"
        case (.medium, .none):
            return "CLI、登录和辅助功能通过后，自动配置全局技能及 AGENTS.md。"
        }
    }

    func check(completion: @escaping (Bool) -> Void) {
        run(.checking, completion: completion) {
            self.configuration = nil
            if self.level == .medium {
                self.cli = await DoubaoCLI.locate()
                self.loginVerified = false
                if let cli = self.cli {
                    self.installationProblem = nil
                    self.loginVerified = try await DoubaoCLI.verifyLogin(cli)
                } else {
                    self.installationProblem = await DoubaoCLI.installationProblem()
                }
            }
            try Task.checkCancellation()
            guard self.accessibility, self.level == .low || self.loginVerified else { return }
            let bundled = self.level == .medium ? Bundle.main.url(forResource: "doubao-work-agent", withExtension: nil) : nil
            self.configuration = try self.skills.configureForWork(level: self.level, from: bundled)
        }
    }

    func reportMonitoringFailure() {
        error = "无法启用划词监听。请检查辅助功能权限后重新检查。"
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

    func cancelPendingCheckOrLogin() {
        if operation == .checking || operation == .login { job?.cancel() }
    }

    private func run(_ operation: Operation, completion: ((Bool) -> Void)? = nil,
                     action: @escaping @MainActor () async throws -> Void) {
        guard job == nil else { return }
        self.operation = operation
        error = nil
        job = Task {
            do {
                try await action()
            } catch is CancellationError {
                // The user may dismiss a check or cancel an unconfirmed QR login.
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
            qr = nil
            self.operation = nil
            job = nil
            completion?(!Task.isCancelled)
        }
    }
}

private struct SetupView: View {
    @ObservedObject var model: SetupModel
    let checkForWork: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("逗包上班前的配置检查").font(.title2.weight(.semibold))
                        Text(model.level == .low
                             ? "检查辅助功能并准备飞书文档链接规则。"
                             : "检查官方 CLI、登录和辅助功能，备齐后自动配置全局技能。")
                            .foregroundStyle(.secondary)
                    }

                    VStack(spacing: 0) {
                        if model.level == .medium {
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
                        }
                        step("辅助功能", detail: model.accessibility ? "划词已获授权" : "在系统设置中允许逗包派活",
                             ready: model.accessibility) {
                            if !model.accessibility {
                                Button("打开系统设置", action: model.openAccessibility)
                            }
                        }
                        Divider().padding(.horizontal, 14)
                        step(model.level == .low ? "飞书文档链接规则" : "全局技能和 AGENTS.md",
                             detail: model.configurationDetail, ready: model.configuration != nil) {
                            EmptyView()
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
                Button("稍后", action: close)
                Button(model.isReady && model.error == nil ? "逗包上班" : "重新检查", action: checkForWork)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.operation != nil)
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
