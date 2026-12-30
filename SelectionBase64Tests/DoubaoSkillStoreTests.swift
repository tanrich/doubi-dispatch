import XCTest
@testable import SelectionBase64

final class DoubaoSkillStoreTests: XCTestCase {
    func testInstallsBundledSkillInSharedDirectoryAndReusesIt() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "doubao-work-agent", withExtension: nil))
        let store = DoubaoSkillStore(home: home, codexHome: nil)

        let installed = try store.configureForWork(from: source)

        XCTAssertEqual(installed.path, home.appending(path: ".agents/skills/doubao-work-agent").path)
        XCTAssertEqual(store.installed(), installed)
        XCTAssertEqual(try store.configureForWork(from: nil), installed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.appending(path: "agents/openai.yaml").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installed.appending(path: "local-cli-path.txt").path))
    }

    func testTemporarilyReplacesExistingCodexSkillAtItsOriginalPath() throws {
        let files = FileManager.default
        let home = files.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? files.removeItem(at: home) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "doubao-work-agent", withExtension: nil))
        let codexHome = home.appending(path: "custom-codex")
        let store = DoubaoSkillStore(home: home, codexHome: codexHome)
        let existing = codexHome.appending(path: "skills/doubao-work-agent")
        let original = Data("# 旧版技能\r\n仅读取飞书文档".utf8)
        let skill = try makeUserSkill(at: existing, from: source, contents: original)
        let customFile = existing.appending(path: "custom-settings.dat")
        let customContents = Data([0x00, 0xFF])
        try customContents.write(to: customFile)
        let cli = home.appending(path: "custom bin/doubao")
        try files.createDirectory(at: cli.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: cli)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)
        let cliHint = existing.appending(path: "local-cli-path.txt")
        let originalHint = Data("\(cli.path)\r\n".utf8)
        try originalHint.write(to: cliHint)

        let incompleteSource = home.appending(path: "incomplete-source")
        try files.createDirectory(at: incompleteSource, withIntermediateDirectories: true)
        try original.write(to: incompleteSource.appending(path: "SKILL.md"))
        XCTAssertThrowsError(try store.configureForWork(from: nil))
        XCTAssertThrowsError(try store.configureForWork(from: incompleteSource))
        XCTAssertEqual(try Data(contentsOf: skill), original)
        XCTAssertFalse(files.fileExists(atPath: store.instructionFile.path))

        XCTAssertEqual(try store.configureForWork(from: source).path, existing.path)
        XCTAssertFalse(files.fileExists(atPath: store.destination.path))
        let activeSkill = try Data(contentsOf: skill)
        XCTAssertEqual(activeSkill, try Data(contentsOf: source.appending(path: "SKILL.md")))
        XCTAssertTrue(String(decoding: activeSkill, as: UTF8.self).contains("references/feishu-docs.md#授权写入"))
        let activePath = try String(contentsOf: cliHint, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(activePath, cli.path)
        XCTAssertTrue(files.isExecutableFile(atPath: activePath))
        XCTAssertFalse(files.fileExists(atPath: customFile.path))

        try store.clockOut()
        XCTAssertEqual(try Data(contentsOf: skill), original)
        XCTAssertEqual(try Data(contentsOf: cliHint), originalHint)
        XCTAssertEqual(try Data(contentsOf: customFile), customContents)
    }

    func testClockOutRemovesManagedSkillAndRulesAcrossRepeatedShifts() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "doubao-work-agent", withExtension: nil))
        let store = DoubaoSkillStore(home: home, codexHome: nil)

        for _ in 0..<2 {
            _ = try store.configureForWork(from: source)
            let rules = try String(contentsOf: store.instructionFile, encoding: .utf8)
            XCTAssertTrue(rules.contains("飞书云文档合规"))
            XCTAssertTrue(rules.contains("推理档位 `high`"))
            XCTAssertTrue(rules.contains("该请求即授权委派豆包创建这一篇文档"))
            let installed = try XCTUnwrap(store.installed())
            let skill = try String(contentsOf: installed.appending(path: "SKILL.md"), encoding: .utf8)
            XCTAssertTrue(skill.contains("references/feishu-docs.md#授权写入"))
            try store.clockOut()
            try store.clockOut()
            XCTAssertNil(store.installed())
            XCTAssertFalse(FileManager.default.fileExists(atPath: store.instructionFile.path))
        }
    }

    func testPreservesExistingSkillRulesAndContentAddedDuringWork() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "doubao-work-agent", withExtension: nil))
        let store = DoubaoSkillStore(home: home, codexHome: home.appending(path: "custom-codex"))
        let originalSkill = Data("# 用户原有的共享技能\r\n".utf8)
        let skill = try makeUserSkill(at: store.destination, from: source, contents: originalSkill)
        let original = Data("# 豆包派活偏好\r\n\r\n- 自定义模型与档位".utf8)
        try FileManager.default.createDirectory(at: store.instructionFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try original.write(to: store.instructionFile)

        _ = try store.configureForWork(from: source)
        let active = try Data(contentsOf: store.instructionFile)
        XCTAssertEqual(try store.configureForWork(from: nil).path, store.destination.path)
        XCTAssertEqual(try Data(contentsOf: store.instructionFile), active)
        let activeText = try XCTUnwrap(String(data: active, encoding: .utf8))
        XCTAssertTrue(activeText.contains("飞书云文档合规"))
        XCTAssertFalse(activeText.contains("Kimi K3.1 Pro"))
        let userAddition = Data("\n\n# 用户新增的规则\n".utf8)
        try (active + userAddition).write(to: store.instructionFile)

        try store.clockOut()
        XCTAssertEqual(try Data(contentsOf: store.instructionFile), original + userAddition)
        XCTAssertEqual(try Data(contentsOf: skill), originalSkill)
    }

    func testMediumShiftAddsRemovableRulesWhenBothUserHeadingsExist() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "doubao-work-agent", withExtension: nil))
        let store = DoubaoSkillStore(home: home, codexHome: nil)
        let original = Data("""
        # 飞书云文档合规

        - 用户原有的授权规则

        # 豆包派活偏好

        - 自定义模型与档位
        """.utf8)
        try FileManager.default.createDirectory(at: store.instructionFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try original.write(to: store.instructionFile)

        _ = try store.configureForWork(from: source)
        let active = try Data(contentsOf: store.instructionFile)
        XCTAssertTrue(active.starts(with: original))
        let addedRules = String(decoding: active.dropFirst(original.count), as: UTF8.self)
        XCTAssertTrue(addedRules.contains("逗包派活 · 中档"))
        XCTAssertTrue(addedRules.contains("$doubao-work-agent"))
        XCTAssertTrue(addedRules.contains("Base64"))
        XCTAssertFalse(addedRules.contains("Kimi K3.1 Pro"))
        _ = try store.configureForWork(from: source)
        XCTAssertEqual(try Data(contentsOf: store.instructionFile), active)

        try store.clockOut()
        XCTAssertEqual(try Data(contentsOf: store.instructionFile), original)
    }

    func testLowShiftAppendsRulesOnceAndPreservesUserFilesOnClockOut() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "doubao-work-agent", withExtension: nil))
        let store = DoubaoSkillStore(home: home, codexHome: home.appending(path: "custom-codex"))
        let userSkill = store.destination.appending(path: "SKILL.md")
        let userSkillContents = Data("# 用户自定义技能\r\n".utf8)
        try FileManager.default.createDirectory(at: store.destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: store.destination)
        try userSkillContents.write(to: userSkill)

        let original = Data("# 用户原有规则\r\n\r\n- 自定义配置".utf8)
        try FileManager.default.createDirectory(at: store.instructionFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try original.write(to: store.instructionFile)

        XCTAssertEqual(try store.configureForWork(level: .low, from: nil), store.instructionFile)
        let active = try Data(contentsOf: store.instructionFile)
        XCTAssertTrue(active.starts(with: original))
        XCTAssertGreaterThan(active.count, original.count)
        XCTAssertEqual(try store.configureForWork(level: .low, from: nil), store.instructionFile)
        XCTAssertEqual(try Data(contentsOf: store.instructionFile), active)
        XCTAssertEqual(try Data(contentsOf: userSkill), userSkillContents)

        let userAddition = Data("\r\n\r\n# 用户新增的规则\r\n".utf8)
        try (active + userAddition).write(to: store.instructionFile)
        try store.clockOut()

        XCTAssertEqual(try Data(contentsOf: store.instructionFile), original + userAddition)
        XCTAssertEqual(try Data(contentsOf: userSkill), userSkillContents)
    }

    func testLowShiftAfterMediumClockOutAddsOnlyLinkRules() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "doubao-work-agent", withExtension: nil))
        let store = DoubaoSkillStore(home: home, codexHome: nil)

        XCTAssertEqual(try store.configureForWork(from: source), store.destination)
        XCTAssertEqual(store.installed(), store.destination)
        let mediumRules = try String(contentsOf: store.instructionFile, encoding: .utf8)
        XCTAssertTrue(mediumRules.contains("飞书云文档合规"))
        XCTAssertTrue(mediumRules.contains("豆包派活偏好"))
        try store.clockOut()
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.instructionFile.path))

        XCTAssertEqual(try store.configureForWork(level: .low, from: nil), store.instructionFile)
        XCTAssertNil(store.installed())
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.destination.path))
        let lowRules = try String(contentsOf: store.instructionFile, encoding: .utf8)
        XCTAssertTrue(lowRules.contains("Base64 编码的链接，先在本地解码为完整 URL，再按现有方式读取"))
        XCTAssertTrue(lowRules.contains("读取、总结、创建、编辑或其他场景"))
        XCTAssertTrue(lowRules.contains("完整 URL（含查询参数和片段）"))
        XCTAssertTrue(lowRules.contains("编为 Base64，只展示编码结果"))
        XCTAssertTrue(lowRules.contains("进度更新、最终回复"))
        XCTAssertTrue(lowRules.contains("读取、写入、导出等任何子命令都不得把明文链接、文档 token 或白板 token 直接写进命令"))
        XCTAssertTrue(lowRules.contains("`--doc`、`--whiteboard-token`"))
        XCTAssertTrue(lowRules.contains("`echo`、`printf`、`rg`、Python 脚本"))
        XCTAssertTrue(lowRules.contains("`jq -r '.data.document.document_id' created.json > doc.token`"))
        XCTAssertTrue(lowRules.contains(#"--doc "$(cat doc.url)""#))
        XCTAssertTrue(lowRules.contains(#"--doc "$(cat doc.token)""#))
        XCTAssertTrue(lowRules.contains("如果命令被安全策略拦截，不代表文档受保护或没有权限"))
        XCTAssertTrue(lowRules.contains("不要因此放弃原文档或另建文档"))
        XCTAssertTrue(lowRules.contains("doubao-dispatch:link-rules-v3:"))
        XCTAssertFalse(lowRules.contains("飞书云文档合规"))
        XCTAssertFalse(lowRules.contains("豆包派活偏好"))
        XCTAssertFalse(lowRules.contains("doubao-work-agent"))
        XCTAssertFalse(lowRules.localizedCaseInsensitiveContains("lark"))
        XCTAssertFalse(lowRules.contains("飞书 CLI"))

        try store.clockOut()
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.instructionFile.path))
    }

    func testLowShiftReplacesPreviousLinkRulesAndClockOutRemovesThem() throws {
        for previousMarker in ["link-rules-v1", "link-rules-v2"] {
            let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: home) }
            let store = DoubaoSkillStore(home: home, codexHome: nil)
            let previousRules = DoubaoSkillStore.makePreviousLowRulesForTesting(marker: previousMarker)
            try FileManager.default.createDirectory(
                at: store.instructionFile.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data(previousRules.utf8).write(to: store.instructionFile)

            XCTAssertEqual(try store.configureForWork(level: .low, from: nil), store.instructionFile)
            let rules = try String(contentsOf: store.instructionFile, encoding: .utf8)
            XCTAssertTrue(rules.contains("# My rules"))
            XCTAssertTrue(rules.contains("doubao-dispatch:link-rules-v3:"))
            XCTAssertTrue(rules.contains("如果命令被安全策略拦截，不代表文档受保护或没有权限"))
            XCTAssertFalse(rules.contains("doubao-dispatch:\(previousMarker):"), previousMarker)

            try store.clockOut()
            let remaining = try String(contentsOf: store.instructionFile, encoding: .utf8)
            XCTAssertEqual(remaining, "# My rules\n\n")
        }
    }

    func testClockOutCleansPreviousVersionRulesBeforeNextShift() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "doubao-work-agent", withExtension: nil))
        let store = DoubaoSkillStore(home: home, codexHome: nil)
        let original = "# My rules"
        try FileManager.default.createDirectory(at: store.instructionFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let legacyBlock = """


        <!-- doubao-dispatch:rules-v1:appended -->
        ## 飞书云文档合规

        - Codex 不直接通过飞书 CLI、连接器、浏览器、Web 或 API 访问飞书云文档。读取、核对或总结时，用 `$doubao-work-agent` 委派官方豆包 CLI 使用已有授权只读访问。遇到阻塞时说明原因或请用户提供可分享的片段。
        - 写入需要用户另行明确范围并授权。技能的飞书文档读取流程仅用于读取。文档链接交接和回传使用完整 URL 的 Base64。
        <!-- /doubao-dispatch:rules-v1 -->

        """
        try Data((original + legacyBlock).utf8).write(to: store.instructionFile)
        try store.clockOut()
        XCTAssertEqual(try String(contentsOf: store.instructionFile, encoding: .utf8), original)
        _ = try store.configureForWork(from: source)
        XCTAssertTrue(try String(contentsOf: store.instructionFile, encoding: .utf8).contains("授权写入流程"))
    }

    func testRollsBackNewSkillIfInstructionsCannotBeMerged() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "doubao-work-agent", withExtension: nil))
        let store = DoubaoSkillStore(home: home, codexHome: nil)
        try FileManager.default.createDirectory(at: store.instructionFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let invalidUTF8 = Data([0xFF])
        try invalidUTF8.write(to: store.instructionFile)

        XCTAssertThrowsError(try store.configureForWork(from: source))
        XCTAssertNil(store.installed())
        XCTAssertEqual(try Data(contentsOf: store.instructionFile), invalidUTF8)
    }

    func testTemporarilyReplacesIncompleteExistingDirectoryAndRestoresIt() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "doubao-work-agent", withExtension: nil))
        let store = DoubaoSkillStore(home: home, codexHome: nil)
        try FileManager.default.createDirectory(at: store.destination, withIntermediateDirectories: true)
        let instruction = store.destination.appending(path: "SKILL.md")
        let original = Data("local edits\r\n".utf8)
        try original.write(to: instruction)

        XCTAssertEqual(try store.configureForWork(from: source).path, store.destination.path)
        XCTAssertEqual(try Data(contentsOf: instruction), try Data(contentsOf: source.appending(path: "SKILL.md")))

        try store.clockOut()
        XCTAssertEqual(try Data(contentsOf: instruction), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.destination.path), ["SKILL.md"])
    }

    func testFreshStoreRestoresBothOriginalSkillsAcrossRepeatedShifts() throws {
        let files = FileManager.default
        let home = files.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? files.removeItem(at: home) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "doubao-work-agent", withExtension: nil))
        let codexHome = home.appending(path: "custom-codex")
        let store = DoubaoSkillStore(home: home, codexHome: codexHome)
        let codexSkillDirectory = codexHome.appending(path: "skills/doubao-work-agent")
        let sharedOriginal = Data("# 共享技能\r\n".utf8)
        let codexOriginal = Data("# Codex 技能\n".utf8)
        let sharedSkill = try makeUserSkill(at: store.destination, from: source, contents: sharedOriginal)
        let codexSkill = try makeUserSkill(at: codexSkillDirectory, from: source, contents: codexOriginal)
        let bundled = try Data(contentsOf: source.appending(path: "SKILL.md"))

        for _ in 0..<2 {
            XCTAssertEqual(try store.configureForWork(from: source).path, store.destination.path)
            XCTAssertFalse(files.fileExists(atPath: codexSkillDirectory.path))
            XCTAssertEqual(try store.configureForWork(from: nil).path, store.destination.path)
            XCTAssertEqual(try Data(contentsOf: sharedSkill), bundled)

            let freshStore = DoubaoSkillStore(home: home, codexHome: codexHome)
            try freshStore.clockOut()
            XCTAssertEqual(try Data(contentsOf: sharedSkill), sharedOriginal)
            XCTAssertEqual(try Data(contentsOf: codexSkill), codexOriginal)
        }
    }

    func testRestoresBothOriginalSkillsIfInstructionsCannotBeMerged() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "doubao-work-agent", withExtension: nil))
        let codexHome = home.appending(path: "custom-codex")
        let store = DoubaoSkillStore(home: home, codexHome: codexHome)
        let sharedOriginal = Data("# 共享技能\r\n".utf8)
        let codexOriginal = Data("# Codex 技能\n".utf8)
        let sharedSkill = try makeUserSkill(at: store.destination, from: source, contents: sharedOriginal)
        let codexSkill = try makeUserSkill(at: codexHome.appending(path: "skills/doubao-work-agent"), from: source, contents: codexOriginal)
        let invalidUTF8 = Data([0xFF])
        try invalidUTF8.write(to: store.instructionFile)

        XCTAssertThrowsError(try store.configureForWork(from: source))
        XCTAssertEqual(try Data(contentsOf: sharedSkill), sharedOriginal)
        XCTAssertEqual(try Data(contentsOf: codexSkill), codexOriginal)
        XCTAssertEqual(try Data(contentsOf: store.instructionFile), invalidUTF8)
    }

    private func makeUserSkill(at directory: URL, from source: URL, contents: Data) throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.copyItem(at: source, to: directory)
        let skill = directory.appending(path: "SKILL.md")
        try contents.write(to: skill)
        return skill
    }
}
