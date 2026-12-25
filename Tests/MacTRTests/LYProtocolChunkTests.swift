// LYProtocolChunkTests.swift — frame chunking must not emit an empty chunk
// when the JPEG size is an exact multiple of the chunk payload size.

import Foundation
import Testing

@testable import MacTR

@Test("exact multiple of 496 fills the last chunk instead of adding an empty one")
func exactMultipleHasNoEmptyChunk() {
    let layout = LYProtocol.chunkLayout(totalSize: 496 * 3)
    #expect(layout.count == 3)
    #expect(layout.lastDataLen == 496)
}

@Test("one byte over rolls into a new final chunk")
func remainderRollsIntoFinalChunk() {
    let layout = LYProtocol.chunkLayout(totalSize: 496 * 3 + 1)
    #expect(layout.count == 4)
    #expect(layout.lastDataLen == 1)
}

@Test("tiny frame fits one chunk")
func tinyFrameFitsOneChunk() {
    let layout = LYProtocol.chunkLayout(totalSize: 1)
    #expect(layout.count == 1)
    #expect(layout.lastDataLen == 1)
}

@Test("empty frame keeps the historical single empty chunk")
func emptyFrameKeepsSingleEmptyChunk() {
    let layout = LYProtocol.chunkLayout(totalSize: 0)
    #expect(layout.count == 1)
    #expect(layout.lastDataLen == 0)
}

@Test("packFrame aligns chunks, writes LE headers, and zeroes padding for both PIDs")
func packFrameHeadersAndAlignment() {
    var payload = Data(count: 496 + 10)
    for i in 0..<payload.count { payload[i] = UInt8((i * 13 + 7) & 0xFF) }

    // LY (0x5408): cmd 0x01, aligned to 4 chunks (2048 bytes)
    var buf: [UInt8] = []
    let lenLY = LYProtocol.packFrame(jpegData: payload, pid: 0x5408, into: &buf)
    #expect(lenLY == 4 * 512)
    #expect(buf[0] == 0x01 && buf[1] == 0xFF)
    #expect(buf[8] == 0x01)
    #expect(readLE32(buf, 2) == UInt32(payload.count))
    #expect(readLE16(buf, 6) == 496)
    #expect(readLE16(buf, 9) == 2)
    #expect(readLE16(buf, 11) == 0)
    #expect(Array(buf[13..<16]) == [0, 0, 0])
    #expect(Array(buf[16..<512]) == Array(payload[0..<496]))

    // Chunk 1 header & partial payload
    #expect(buf[512] == 0x01 && buf[513] == 0xFF)
    #expect(readLE16(buf, 512 + 6) == 10)
    #expect(readLE16(buf, 512 + 11) == 1)
    #expect(Array(buf[512 + 16..<512 + 26]) == Array(payload[496..<506]))
    #expect(buf[(512 + 26)..<1024].allSatisfy { $0 == 0 })
    #expect(buf[1024..<2048].allSatisfy { $0 == 0 })

    // LY1 (0x5409): cmd 0x02, aligned to 1 chunk
    let lenLY1 = LYProtocol.packFrame(jpegData: payload, pid: 0x5409, into: &buf)
    #expect(lenLY1 == 2 * 512)
    #expect(buf[8] == 0x02)
}

@Test("reusing packFrame buffer clears all stale padding bytes")
func packFrameReuseZeroesStaleBytes() {
    var buf: [UInt8] = []
    let big = Data(repeating: 0xAB, count: 496 * 5)
    _ = LYProtocol.packFrame(jpegData: big, pid: 0x5408, into: &buf)

    let small = Data(repeating: 0xCD, count: 12)
    let len = LYProtocol.packFrame(jpegData: small, pid: 0x5408, into: &buf)
    #expect(len == 4 * 512)
    #expect(Array(buf[13..<16]) == [0, 0, 0])
    #expect(Array(buf[16..<28]) == Array(repeating: 0xCD, count: 12))
    #expect(buf[28..<2048].allSatisfy { $0 == 0 })
}

@Test("isNotReadyReply detects booting panel replies only")
func handshakeNotReadyDetection() {
    var notReady = [UInt8](repeating: 0, count: 37)
    notReady[0] = 0x03
    notReady[1] = 0xFF
    notReady[8] = 0x02
    #expect(LYProtocol.isNotReadyReply(notReady))

    var ready = notReady
    ready[8] = 0x01
    #expect(!LYProtocol.isNotReadyReply(ready))
    #expect(!LYProtocol.isNotReadyReply([0x03, 0xFF, 0x00]))
}

private func readLE16(_ buf: [UInt8], _ offset: Int) -> UInt16 {
    UInt16(buf[offset]) | (UInt16(buf[offset + 1]) << 8)
}

private func readLE32(_ buf: [UInt8], _ offset: Int) -> UInt32 {
    UInt32(buf[offset])
        | (UInt32(buf[offset + 1]) << 8)
        | (UInt32(buf[offset + 2]) << 16)
        | (UInt32(buf[offset + 3]) << 24)
}
