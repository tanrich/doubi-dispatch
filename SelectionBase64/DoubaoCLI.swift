import Darwin
import Foundation

nonisolated enum DoubaoCLI {
    private static let package = "@bytedance/doubao-cli@2.39.1"
    private static let registry = "https://registry.npmjs.org/"
    private static let helpMarkers = [
        "auth status", "model list", "--export", "--output-format", "stream-json", "--permission-mode"
    ]
    private static let installer = Installer()
    private static let invalidOverride = "DOUBAO_WORK_CLI_BIN 须指向支持本技能命令的官方 CLI 绝对路径。"

    static func locate() async -> URL? {
        let environment = commandEnvironment()
        let recorded = DoubaoSkillStore.current.installed()?.appendingPathComponent("local-cli-path.txt")
        let recordedPath = recorded.flatMap { try? String(contentsOf: $0, encoding: .utf8) }?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let defaults = [officialRuntime.appendingPathComponent("current/doubao").path, recordedPath,
                        npmPrefix.appendingPathComponent("bin/doubao").path].compactMap { $0 }
            + searchDirectories().map { $0 + "/doubao" }
        let candidates = cliOverride.map { [$0] } ?? defaults

        var checked = Set<URL>()
        for path in candidates {
            guard !Task.isCancelled else { return nil }
            guard let candidate = executable(at: path) else { continue }
            let resolved = candidate.resolvingSymlinksInPath()
            guard resolved.lastPathComponent != "doubao.mjs", checked.insert(resolved).inserted else { continue }
            if let result = try? await run(resolved, ["--help"], action: "检查豆包 CLI", timeout: 4,
                                           environment: environment),
               result.succeeded, helpMarkers.allSatisfy(result.output.contains) {
                return resolved
            }
        }
        return nil
    }

    static func installationProblem() async -> String? {
        if cliOverride != nil { return invalidOverride }
        do {
            _ = try await availableNPM()
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    static func install() async throws -> URL {
        try await installer.install()
    }

    static func verifyLogin(_ executable: URL) async throws -> Bool {
        let action = "验证豆包登录"
        let result = try await run(executable, ["auth", "status", "--verify"], action: action, timeout: 30)
        if result.succeeded && result.output.contains("登录成功，账号已通过验证") { return true }
        if result.isNetworkFailure { throw result.failure(action) }
        let signedOut = ["当前未登录", "登录凭据或账号身份已失效", "未找到通过验证的账号会话"]
        if result.exited && signedOut.contains(where: result.output.contains) { return false }
        throw result.failure(action)
    }

    static func login(_ executable: URL, onQR: @escaping @Sendable (Data) async -> Void) async throws {
        if try await verifyLogin(executable) { return }

        let (images, delivery) = AsyncStream.makeStream(of: Data.self)
        async let command: CommandResult = {
            defer { delivery.finish() }
            return try await run(executable, ["login", "--qr=png"], action: "豆包扫码登录", timeout: 360) { image in
                delivery.yield(image)
            }
        }()
        for await image in images {
            try Task.checkCancellation()
            await onQR(image)
        }
        let result = try await command
        if !result.succeeded {
            if result.output.contains("二维码已过期") || result.output.contains("等待扫码确认超时") {
                throw Failure("豆包登录二维码已过期，请重新扫码。")
            }
            if result.output.contains("拒绝登录") {
                throw Failure("豆包登录已在手机上被拒绝。")
            }
            throw result.failure("豆包扫码登录")
        }
        guard try await verifyLogin(executable) else {
            throw Failure("扫码结束后，豆包账号仍需登录。请重新扫码。")
        }
    }

    private actor Installer {
        private var isInstalling = false

        func install() async throws -> URL {
            guard !isInstalling else { throw Failure("豆包 CLI 正在安装，请稍候。") }
            isInstalling = true
            defer { isInstalling = false }

            if let existing = await locate() { return existing }
            if cliOverride != nil { throw Failure(invalidOverride) }
            let npm = try await availableNPM()
            // Another installer may have finished while Node and npm were being checked.
            if let existing = await locate() { return existing }
            try Task.checkCancellation()
            for entry in ["current", "update-state.json"] {
                var info = stat()
                let path = officialRuntime.appendingPathComponent(entry).path
                if lstat(path, &info) == 0 || errno != ENOENT {
                    throw Failure("检测到豆包 CLI 的现有安装或安装记录。请在官方 CLI 可用后重试。")
                }
            }
            do {
                try FileManager.default.createDirectory(at: npmPrefix, withIntermediateDirectories: true)
            } catch {
                throw Failure("无法创建豆包 CLI 的独立 npm 安装目录，请检查用户目录权限。")
            }

            // The official postinstall uses its shared native runtime. All three stdio streams
            // are noninteractive, so postinstall cannot confirm stopping a running instance.
            let result = try await run(npm.executable, [
                "install", "--global", "--prefix", npmPrefix.path, "--cache", npmPrefix.appendingPathComponent("cache").path,
                "--registry=\(registry)", "--@bytedance:registry=\(registry)", "--foreground-scripts",
                "--ignore-scripts=false", "--no-audit", "--no-fund", "--logs-max=0", package
            ], action: "安装豆包 CLI", timeout: 600, environment: npm.environment)
            if let installed = await locate() { return installed }
            try Task.checkCancellation()
            guard result.succeeded else {
                if result.output.contains("无法获取运行锁") {
                    throw Failure("豆包 CLI 正在运行或安装中，请稍后重试。")
                }
                throw result.failure("安装豆包 CLI")
            }
            throw Failure("npm 已完成安装，但无法验证官方豆包 CLI。")
        }
    }

    private static var officialRuntime: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/doubao_cli/app", isDirectory: true)
    }

    private static var cliOverride: String? {
        let path = ProcessInfo.processInfo.environment["DOUBAO_WORK_CLI_BIN"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return path.flatMap { $0.isEmpty ? nil : $0 }
    }

    private static var npmPrefix: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SelectionBase64/DoubaoCLI/npm", isDirectory: true)
    }

    private static func availableNPM() async throws -> (executable: URL, environment: [String: String]) {
        try Task.checkCancellation()
        var arm64: Int32 = 0
        var size = MemoryLayout.size(ofValue: arm64)
        guard sysctlbyname("hw.optional.arm64", &arm64, &size, nil, 0) == 0, arm64 == 1 else {
            throw Failure("豆包 CLI 的 macOS 安装包仅支持 Apple Silicon（ARM64）。")
        }

        let directories = searchDirectories()
        let npmCandidates = directories.compactMap { executable(at: $0 + "/npm") }
        var hasSupportedNode = false
        for directory in directories where !npmCandidates.isEmpty {
            try Task.checkCancellation()
            guard let node = executable(at: directory + "/node") else { continue }
            let environment = commandEnvironment(prepending: directory)
            let expression = "process.platform + '-' + process.arch + ' ' + process.versions.node"
            guard let result = try? await run(node, ["-p", expression], action: "检查 Node.js", timeout: 5,
                                              environment: environment), result.succeeded else { continue }
            let fields = result.stdout.split(whereSeparator: \.isWhitespace)
            guard fields.count == 2, fields[0] == "darwin-arm64",
                  let major = fields[1].split(separator: ".").first.flatMap({ Int($0) }), major >= 18 else { continue }
            hasSupportedNode = true

            let sameDirectory = executable(at: directory + "/npm")
            for npm in [sameDirectory].compactMap({ $0 }) + npmCandidates.filter({ $0 != sameDirectory }) {
                try Task.checkCancellation()
                if let probe = try? await run(npm, ["--version", "--logs-max=0"], action: "检查 npm", timeout: 5,
                                              environment: environment), probe.succeeded,
                   probe.stdout.split(whereSeparator: \.isWhitespace).last?
                       .split(separator: ".").first.flatMap({ Int($0) }) != nil {
                    return (npm, environment)
                }
            }
        }
        try Task.checkCancellation()
        if npmCandidates.isEmpty || hasSupportedNode {
            throw Failure("未找到可用的 npm。请安装包含 npm 的 ARM64 Node.js 18 或更新版本。")
        }
        throw Failure("未找到可用的 ARM64 Node.js 18 或更新版本。")
    }

    private static func searchDirectories() -> [String] {
        let inherited = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        let home = FileManager.default.homeDirectoryForCurrentUser
        let nvm = home.appendingPathComponent(".nvm/versions/node", isDirectory: true)
        let nodeVersions = (try? FileManager.default.contentsOfDirectory(atPath: nvm.path)) ?? []
        let nvmBins = nodeVersions.filter { $0.hasPrefix("v") }
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            .map { nvm.appendingPathComponent($0).appendingPathComponent("bin").path }
        let defaults = ["/opt/homebrew/bin", "/usr/local/bin", home.path + "/.local/bin", home.path + "/.volta/bin",
                        "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        var seen = Set<String>()
        return (inherited + defaults + nvmBins).filter { $0.hasPrefix("/") && seen.insert($0).inserted }
    }

    private static func commandEnvironment(prepending directory: String? = nil) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        var directories = searchDirectories()
        if let directory {
            directories.removeAll { $0 == directory }
            directories.insert(directory, at: 0)
        }
        environment["PATH"] = directories.joined(separator: ":")
        environment["NO_COLOR"] = "1"
        environment.removeValue(forKey: "FORCE_COLOR")
        environment.removeValue(forKey: "DOUBAO_CLI_INSTALL_OPERATION")
        environment.removeValue(forKey: "DOUBAO_CLI_WAIT_FOR_RUNTIME")
        return environment
    }

    private static func executable(at path: String) -> URL? {
        guard path.hasPrefix("/"), !path.utf8.contains(0),
              FileManager.default.isExecutableFile(atPath: path) else { return nil }
        let url = URL(fileURLWithPath: path)
        guard (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        else { return nil }
        return url
    }

    private struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private struct CommandResult: Sendable {
        let status: Int32
        let exited: Bool
        let stdout: String
        let stderr: String

        var succeeded: Bool { exited && status == 0 }
        var output: String { stdout + "\n" + stderr }

        var isNetworkFailure: Bool {
            let markers = ["请检查网络后重试", "HTTPS 证书校验失败", "服务暂时不可用", "EAI_AGAIN", "ENOTFOUND",
                           "ECONNREFUSED", "ECONNRESET", "ETIMEDOUT", "failed to connect", "could not resolve host"]
            let diagnostic = output
            return markers.contains { diagnostic.localizedCaseInsensitiveContains($0) }
        }

        func failure(_ action: String) -> Failure {
            if isNetworkFailure { return Failure("\(action)失败，网络连接或服务异常。请检查网络后重试。") }
            let detail = exited ? "退出码 \(status)" : "信号 \(status)"
            return Failure("\(action)失败（\(detail)）。")
        }
    }

    private final class CancellationFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false

        func cancel() { lock.withLock { cancelled = true } }
        var isCancelled: Bool { lock.withLock { cancelled } }
    }

    private static func run(_ executable: URL, _ arguments: [String], action: String, timeout: TimeInterval,
                            environment: [String: String]? = nil,
                            onQR: (@Sendable (Data) -> Void)? = nil) async throws -> CommandResult {
        let cancellation = CancellationFlag()
        let environment = environment ?? commandEnvironment()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let result = try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result {
                        try runBlocking(executable, arguments, action: action, timeout: timeout,
                                        environment: environment, cancellation: cancellation, onQR: onQR)
                    })
                }
            }
            try Task.checkCancellation()
            return result
        } onCancel: {
            cancellation.cancel()
        }
    }

    private static func runBlocking(_ executable: URL, _ arguments: [String], action: String,
                                    timeout: TimeInterval, environment: [String: String],
                                    cancellation: CancellationFlag, onQR: (@Sendable (Data) -> Void)?) throws -> CommandResult {
        guard !cancellation.isCancelled else { throw CancellationError() }
        guard executable.isFileURL, executable.path.hasPrefix("/") else {
            throw Failure("\(action)失败，CLI 路径必须是绝对文件路径。")
        }

        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        let readers = [stdout.fileHandleForReading, stderr.fileHandleForReading]
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdout
        process.standardError = stderr
        defer { for reader in readers { try? reader.close() } }
        do { try process.run() } catch { throw Failure("\(action)失败，无法启动命令。") }
        // Process closes the parent's copy of the pipe writer when given a Pipe.
        defer {
            if process.isRunning {
                process.terminate()
                let grace = ProcessInfo.processInfo.systemUptime + 0.75
                while process.isRunning && ProcessInfo.processInfo.systemUptime < grace {
                    Thread.sleep(forTimeInterval: 0.025)
                }
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                process.waitUntilExit()
            }
        }

        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var descriptors = readers.map { pollfd(fd: $0.fileDescriptor, events: Int16(POLLIN), revents: 0) }
        var output = [Data(), Data()]
        var lines = [Data(), Data()]
        var buffer = [UInt8](repeating: 0, count: 8192)

        func drain(wait: Int32) throws -> Bool {
            let ready = poll(&descriptors, nfds_t(descriptors.count), wait)
            if ready == 0 || (ready < 0 && errno == EINTR) { return false }
            let readFailure = Failure("\(action)失败，无法读取命令输出。")
            guard ready > 0 else { throw readFailure }
            var readAny = false
            for index in descriptors.indices where descriptors[index].revents != 0 {
                let descriptor = descriptors[index]
                guard descriptor.revents & Int16(POLLNVAL) == 0 else { throw readFailure }
                let count = buffer.withUnsafeMutableBytes { Darwin.read(descriptor.fd, $0.baseAddress, $0.count) }
                if count == 0 {
                    descriptors[index].fd = -1
                    continue
                }
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw readFailure }
                readAny = true
                output[index].append(contentsOf: buffer.prefix(count))
                if output[index].count > 65_536 { output[index].removeFirst(output[index].count - 65_536) }
                if let onQR {
                    lines[index].append(contentsOf: buffer.prefix(count))
                    while let end = lines[index].firstIndex(of: 0x0A) {
                        if !cancellation.isCancelled, let image = try qrImage(from: lines[index][..<end]) { onQR(image) }
                        lines[index].removeSubrange(...end)
                    }
                    if lines[index].count > 16_384 { lines[index].removeAll() }
                }
            }
            return readAny
        }

        while process.isRunning {
            guard !cancellation.isCancelled else { throw CancellationError() }
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                throw Failure("\(action)超时，请重试。")
            }
            _ = try drain(wait: 75)
        }
        // A background service can inherit the pipe. Drain buffered output without waiting for EOF.
        for _ in 0..<64 {
            guard try drain(wait: 0) else { break }
        }
        guard !cancellation.isCancelled else { throw CancellationError() }
        if let onQR {
            for line in lines {
                if let image = try qrImage(from: line) { onQR(image) }
            }
        }
        process.waitUntilExit()
        return CommandResult(status: process.terminationStatus, exited: process.terminationReason == .exit,
                             stdout: String(decoding: output[0], as: UTF8.self),
                             stderr: String(decoding: output[1], as: UTF8.self))
    }

    private static func qrImage(from line: Data) throws -> Data? {
        let text = String(decoding: line, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
        let marker = "QR_IMAGE="
        guard text.hasPrefix(marker) else { return nil }
        let path = String(text.dropFirst(marker.count))
        let failure = Failure("无法读取豆包 CLI 生成的登录二维码，请重新扫码。")
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { throw failure }
        let file = URL(fileURLWithPath: path)
        let maxSize = 2 * 1024 * 1024
        guard file.pathExtension.lowercased() == "png",
              let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, let size = info.fileSize, size > 0, size <= maxSize,
              let handle = try? FileHandle(forReadingFrom: file) else { throw failure }
        defer { try? handle.close() }
        let pngSignature: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
        guard let image = try? handle.read(upToCount: maxSize + 1), image.count <= maxSize,
              image.starts(with: pngSignature) else { throw failure }
        return image
    }
}
