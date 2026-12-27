import Foundation
import SQLite3
import XCTest
@testable import AgentIslandCore

final class CoreHardeningTests: XCTestCase {
    func testStrictSemVerComparison() {
        XCTAssertTrue(UpdateChecker.isNewerVersion("v1.0.1+build.42", than: "1.0.0"))
        XCTAssertTrue(UpdateChecker.isNewerVersion("1.0.0-beta.2", than: "1.0.0-beta.1"))
        XCTAssertTrue(UpdateChecker.isNewerVersion("1.0.0", than: "1.0.0-beta.9"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("1.0.0+build.99", than: "1.0.0"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("invalid-tag", than: "1.0.0"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("1.a.0", than: "1.0.0"))
        XCTAssertNil(SemanticVersion.parse("not-semver"))
        XCTAssertNotNil(SemanticVersion.parse("v1.2.3-rc.1+sha.abc"))
    }

    func testLoopbackOnlyPlainHTTP() {
        XCTAssertTrue(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://localhost:11434/v1/chat/completions")!))
        XCTAssertTrue(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://127.0.0.1:11434/v1/chat/completions")!))
        XCTAssertTrue(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://[::1]:11434/v1/chat/completions")!))
        XCTAssertTrue(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "https://api.example.com/v1/chat/completions")!))
        // Private LAN cleartext HTTP must be rejected now.
        XCTAssertFalse(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://192.168.1.5:11434/v1/chat/completions")!))
        XCTAssertFalse(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://10.0.0.5:8080/v1/chat/completions")!))
        XCTAssertFalse(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://macmini.local:11434/v1/chat/completions")!))
        XCTAssertFalse(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://api.openai.com/v1/chat/completions")!))
    }

    func testDemoFixtureIncludesAllFiveHarnesses() {
        let snap = DemoFixtureProvider.buildSnapshot(officeModeEnabled: true, isEnglish: true)
        let quotaHarnesses = Set((snap.quota?.slots ?? []).map(\.harness))
        XCTAssertEqual(quotaHarnesses, Set(HarnessKind.allCases))

        let workerHarnesses = Set(snap.projects.flatMap { p in
            p.conversations.flatMap { c in c.workers.map(\.source) }
        })
        XCTAssertEqual(workerHarnesses, Set(HarnessKind.allCases))
    }

    func testSQLiteReadOnlyHelperColumnProbeAndDiscovery() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sqlite-helper-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let db5 = tmpDir.appendingPathComponent("state_5.sqlite")
        let db6 = tmpDir.appendingPathComponent("state_6.sqlite")
        for url in [db5, db6] {
            var handle: OpaquePointer?
            XCTAssertEqual(sqlite3_open(url.path, &handle), SQLITE_OK)
            sqlite3_exec(handle, "CREATE TABLE threads (id TEXT PRIMARY KEY, title TEXT);", nil, nil, nil)
            sqlite3_close(handle)
        }
        let discovered = SQLiteReadOnlyHelper.discoverHighestVersionedSQLite(in: tmpDir)
        XCTAssertEqual(discovered?.lastPathComponent, "state_6.sqlite")

        switch SQLiteReadOnlyHelper.open(at: db6.path) {
        case .success(let conn):
            XCTAssertTrue(conn.tableExists("threads"))
            XCTAssertEqual(conn.tableColumns(for: "threads"), Set(["id", "title"]))
        case .failure(let err):
            XCTFail("Expected read-only open to succeed, got \(err)")
        }
    }

    func testOfflineDesktopStatusDeterministicTimestamp() {
        let probe = NativeDesktopProbe()
        let cfg = RemoteGPUConfig(enabled: true, name: "rig", gpuName: "RTX", cpuName: "CPU", sshHost: "host")
        let s1 = probe.offlineStatus(cfg: cfg)
        let s2 = probe.offlineStatus(cfg: cfg)
        XCTAssertEqual(s1, s2)
        XCTAssertEqual(s1.updatedEpoch, 0)
    }

    func testPrivacyDefaultsAreOff() {
        let cfg = PersistedAppConfig()
        XCTAssertFalse(cfg.aiSecretaryEnabled)
        XCTAssertFalse(cfg.aiIncludeMessageSnippets)
        XCTAssertFalse(cfg.aiIncludeLogTail)
    }
}
