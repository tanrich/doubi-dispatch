import XCTest
@testable import SelectionBase64

final class DoubaoSkillStoreTests: XCTestCase {
    func testInstallsBundledSkillInSharedDirectoryAndReusesIt() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "doubao-work-agent", withExtension: nil))
        let store = DoubaoSkillStore(home: home, codexHome: nil)

        let installed = try store.install(from: source)

        XCTAssertEqual(installed.path, home.appending(path: ".agents/skills/doubao-work-agent").path)
        XCTAssertEqual(store.installed(), installed)
        XCTAssertEqual(try store.install(from: nil), installed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.appending(path: "agents/openai.yaml").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installed.appending(path: "local-cli-path.txt").path))
    }

    func testKeepsAnExistingCodexSkillWithoutCreatingAnotherCopy() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "doubao-work-agent", withExtension: nil))
        let codexHome = home.appending(path: "custom-codex")
        let skills = codexHome.appending(path: "skills")
        let existing = skills.appending(path: "doubao-work-agent")
        try FileManager.default.createDirectory(at: skills, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: existing)
        let store = DoubaoSkillStore(home: home, codexHome: codexHome)

        XCTAssertEqual(try store.install(from: source).path, existing.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.destination.path))
    }

    func testLeavesAnIncompleteExistingDirectoryInPlace() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "doubao-work-agent", withExtension: nil))
        let store = DoubaoSkillStore(home: home, codexHome: nil)
        try FileManager.default.createDirectory(at: store.destination, withIntermediateDirectories: true)
        let instruction = store.destination.appending(path: "SKILL.md")
        try Data("local edits".utf8).write(to: instruction)

        XCTAssertThrowsError(try store.install(from: source))
        XCTAssertEqual(try String(contentsOf: instruction, encoding: .utf8), "local edits")
    }
}
