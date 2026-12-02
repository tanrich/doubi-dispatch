import Foundation

struct DoubaoSkillStore {
    private static let name = "doubao-work-agent"
    private static let requiredFiles = [
        "SKILL.md",
        "scripts/resolve-cli.mjs",
        "references/sessions.md",
        "references/feishu-docs.md",
    ]

    let home: URL
    let codexHome: URL?

    static var current: DoubaoSkillStore {
        let override = ProcessInfo.processInfo.environment["CODEX_HOME"]
        let codexHome = override.flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
        return DoubaoSkillStore(home: FileManager.default.homeDirectoryForCurrentUser, codexHome: codexHome)
    }

    var destination: URL {
        home.appending(path: ".agents/skills/\(Self.name)", directoryHint: .isDirectory)
    }

    func installed() -> URL? {
        let legacy = home.appending(path: ".codex", directoryHint: .isDirectory)
        let paths = [destination, (codexHome ?? legacy).appending(path: "skills/\(Self.name)")]
        return paths.first(where: isComplete)
    }

    func install(from source: URL?) throws -> URL {
        if let existing = installed() { return existing }
        guard let source, isComplete(source) else { throw InstallError.missingResources }

        let files = FileManager.default
        let parent = destination.deletingLastPathComponent()
        guard !files.fileExists(atPath: destination.path) else {
            throw InstallError.incompleteExisting(displayPath(destination))
        }
        try files.createDirectory(at: parent, withIntermediateDirectories: true)
        let staging = parent.appending(path: ".\(Self.name)-\(UUID().uuidString)")
        defer { try? files.removeItem(at: staging) }
        try files.copyItem(at: source, to: staging)
        do {
            try files.moveItem(at: staging, to: destination)
        } catch {
            if let existing = installed() { return existing }
            throw error
        }
        return destination
    }

    func displayPath(_ location: URL) -> String {
        let prefix = home.path + "/"
        let path = location.path
        return path.hasPrefix(prefix) ? "~/" + path.dropFirst(prefix.count) : path
    }

    private func isComplete(_ folder: URL) -> Bool {
        Self.requiredFiles.allSatisfy { name in
            let file = folder.appending(path: name)
            let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isReadableKey])
            return values?.isRegularFile == true && values?.isReadable == true
        }
    }

    private enum InstallError: LocalizedError {
        case missingResources
        case incompleteExisting(String)

        var errorDescription: String? {
            switch self {
            case .missingResources:
                return "App 内置的技能文件不完整，请重新安装划词 Base64。"
            case .incompleteExisting(let path):
                return "\(path) 已存在，但缺少技能文件。请检查该目录后重试。"
            }
        }
    }
}
