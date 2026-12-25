// AgentUsageCacheTests.swift — the collector re-read and re-parsed the same
// unchanged transcript tail every 2s tick; parse results are now cached by
// (path, size, mtime) and recomputed only when the file actually changed.

import Foundation
import Testing

@testable import MacTR

private func makeFakeHome() throws -> (home: String, transcript: String) {
    let home = FileManager.default.temporaryDirectory
        .appendingPathComponent("mactr-agent-cache-\(UUID().uuidString)").path
    let projDir = home + "/.claude/projects/test-proj"
    try FileManager.default.createDirectory(atPath: projDir, withIntermediateDirectories: true)
    let transcript = projDir + "/session.jsonl"
    let line = #"{"type":"assistant","message":{"content":[{"type":"text","text":"你好"}]}}"#
    try (line + "\n").write(toFile: transcript, atomically: false, encoding: .utf8)
    return (home, transcript)
}

@Test("an unchanged transcript is parsed once; growth invalidates the cache")
func transcriptParseIsCached() throws {
    let (home, transcript) = try makeFakeHome()
    defer { try? FileManager.default.removeItem(atPath: home) }

    let collector = AgentUsageCollector(home: home)
    _ = collector.collect()
    _ = collector.collect()
    _ = collector.collect()
    #expect(collector.activityParses == 1)

    let fh = try #require(FileHandle(forWritingAtPath: transcript))
    fh.seekToEndOfFile()
    fh.write(Data(#"{"type":"user","message":"more"}"#.utf8) + Data("\n".utf8))
    try fh.close()

    _ = collector.collect()
    #expect(collector.activityParses == 2)
}

@Test("cached and fresh parses produce the same usage")
func cachedParseMatchesFresh() throws {
    let (home, _) = try makeFakeHome()
    defer { try? FileManager.default.removeItem(atPath: home) }

    let collector = AgentUsageCollector(home: home)
    let first = collector.collect()
    let second = collector.collect()

    #expect(first.claude.project == second.claude.project)
    #expect(first.claude.activity == second.claude.activity)
    #expect(first.claude.model == second.claude.model)
}

private func makeCodexFixture(lines: [String]) throws -> (home: String, transcript: String) {
    let home = FileManager.default.temporaryDirectory
        .appendingPathComponent("mactr-codex-quota-\(UUID().uuidString)").path
    let df = DateFormatter()
    df.dateFormat = "yyyy/MM/dd"
    let dir = home + "/.codex/sessions/" + df.string(from: Date())
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let transcript = dir + "/rollout-test.jsonl"
    try (lines.joined(separator: "\n") + "\n").write(toFile: transcript, atomically: false, encoding: .utf8)
    return (home, transcript)
}

@Test("Codex files without used_percent are still throttled and scanned once")
func codexQuotaWithoutReadingIsThrottled() throws {
    let (home, _) = try makeCodexFixture(lines: [
        #"{"timestamp":"2026-12-25T06:00:00Z","payload":{"type":"agent_message","message":"working"}}"#
    ])
    defer { try? FileManager.default.removeItem(atPath: home) }

    let collector = AgentUsageCollector(home: home)
    let first = collector.collect(enabled: [.codex])
    let second = collector.collect(enabled: [.codex])
    let third = collector.collect(enabled: [.codex])

    #expect(first.codex.quotaUsedPercent == nil)
    #expect(second.codex.quotaUsedPercent == nil)
    #expect(third.codex.quotaUsedPercent == nil)
    #expect(collector.quotaFileScans == 1)
}

@Test("Codex quota byte-search finds used_percent across chunk boundaries")
func codexQuotaParsesAcrossChunks() throws {
    let quotaLine = #"{"timestamp":"2026-12-25T06:10:00.000Z","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":42.5,"resets_at":1800000000}}}}"#
    let padding = String(repeating: "x", count: 300 * 1024)
    let fillerLine = #"{"timestamp":"2026-12-25T06:11:00.000Z","payload":{"type":"agent_message","message":""# + padding + #""}}"#
    let (home, _) = try makeCodexFixture(lines: [quotaLine, fillerLine])
    defer { try? FileManager.default.removeItem(atPath: home) }

    let collector = AgentUsageCollector(home: home)
    let snap = collector.collect(enabled: [.codex])

    #expect(snap.codex.quotaUsedPercent == 42.5)
    #expect(snap.codex.quotaResetsAt == Date(timeIntervalSince1970: 1_800_000_000))
    #expect(collector.quotaFileScans == 1)
}

@Test("pre-decoded mascot sprites are available")
func mascotSpritesAreDecoded() {
    #expect(PikachuAsset.image != nil)
    #expect(BongoCatAsset.image != nil)
}
