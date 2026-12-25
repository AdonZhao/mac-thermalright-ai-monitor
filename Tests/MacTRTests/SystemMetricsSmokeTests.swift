// SystemMetricsSmokeTests.swift — the fixed hardware facts must be sane and
// stable across collections (they are read once at init and cached).

import Foundation
import Testing

@testable import MacTR

@Test("hardware constants are sane and identical across collections")
func hardwareConstantsAreStable() {
    let collector = SystemMetricsCollector()

    let cpu1 = collector.collectCPU()
    let mem1 = collector.collectMemory()
    let cpu2 = collector.collectCPU()
    let mem2 = collector.collectMemory()

    #expect(cpu1.pCoreCount > 0)
    #expect(cpu1.pCoreCount == cpu2.pCoreCount)
    #expect(mem1.total > 1 << 30)
    #expect(mem1.total == mem2.total)
    #expect(CoreTopology.types.count == ProcessInfo.processInfo.activeProcessorCount)
    #expect(SystemMetricsCollector.selfFootprintBytes() > 0)
}

@Test("CoreTopology.displayRows orders E-cores then P-cores with true logical indices")
func coreTopologyDisplayRows() {
    let eFirst: [CoreType] = [.efficiency, .efficiency, .performance, .performance, .performance]
    let rows1 = CoreTopology.displayRows(for: eFirst)
    #expect(rows1.map(\.label) == ["E1", "E2", "P1", "P2", "P3"])
    #expect(rows1.map(\.index) == [0, 1, 2, 3, 4])
    #expect(rows1.map(\.isEfficiency) == [true, true, false, false, false])

    let mixed: [CoreType] = [.performance, .efficiency, .performance, .efficiency]
    let rows2 = CoreTopology.displayRows(for: mixed)
    #expect(rows2.map(\.label) == ["E1", "E2", "P1", "P2"])
    #expect(rows2.map(\.index) == [1, 3, 0, 2])
    #expect(rows2.map(\.isEfficiency) == [true, true, false, false])
}
