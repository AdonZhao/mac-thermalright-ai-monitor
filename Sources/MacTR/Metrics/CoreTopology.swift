// CoreTopology.swift — ask the hardware which cores are which
//
// Core type is read from IODeviceTree:/cpus at startup instead of being inferred
// from core counts. Every CPU node exposes `logical-cpu-id` and `cluster-type`
// ("E" or "P"), matching the logical index returned by `host_processor_info()`.
// On Apple Silicon the array starts with the efficiency cluster, so assuming
// performance-first mislabeled every bar.

import Darwin
import Foundation
import IOKit

enum CoreType: Sendable, Equatable {
    case efficiency
    case performance
}

enum CoreTopology {

    /// Core type per logical CPU index, matching `host_processor_info()`.
    static let types: [CoreType] = detect()

    static var eCoreIndices: [Int] { types.indices.filter { types[$0] == .efficiency } }
    static var pCoreIndices: [Int] { types.indices.filter { types[$0] == .performance } }
    static var eCoreCount: Int { eCoreIndices.count }
    static var pCoreCount: Int { pCoreIndices.count }

    /// Display order: efficiency cores first (`E1..En`), then performance cores
    /// (`P1..Pm`), each carrying its true logical index in `perCore`.
    static func displayRows(for coreTypes: [CoreType])
        -> [(index: Int, label: String, isEfficiency: Bool)]
    {
        let eIndices = coreTypes.indices.filter { coreTypes[$0] == .efficiency }
        let pIndices = coreTypes.indices.filter { coreTypes[$0] == .performance }
        var rows: [(index: Int, label: String, isEfficiency: Bool)] = []
        rows.reserveCapacity(eIndices.count + pIndices.count)
        for (n, idx) in eIndices.enumerated() {
            rows.append((index: idx, label: "E\(n + 1)", isEfficiency: true))
        }
        for (n, idx) in pIndices.enumerated() {
            rows.append((index: idx, label: "P\(n + 1)", isEfficiency: false))
        }
        return rows
    }

    // MARK: - Detection

    private static func detect() -> [CoreType] {
        if let dt = fromDeviceTree() {
            let e = dt.filter { $0 == .efficiency }.count
            log("[Topology] device tree: \(dt.count) cores, \(e)E + \(dt.count - e)P, "
                + "order=\(dt.map { $0 == .efficiency ? "E" : "P" }.joined())")
            return dt
        }
        let fb = fromSysctl()
        let e = fb.filter { $0 == .efficiency }.count
        log("[Topology] device tree unavailable — falling back to sysctl counts "
            + "(\(e)E + \(fb.count - e)P, efficiency-first assumed)")
        return fb
    }

    private static func fromDeviceTree() -> [CoreType]? {
        let root = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }

        var iter: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(root, kIODeviceTreePlane, &iter) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iter) }

        var map: [Int: CoreType] = [:]
        var child = IOIteratorNext(iter)
        while child != 0 {
            defer {
                IOObjectRelease(child)
                child = IOIteratorNext(iter)
            }
            var props: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(child, &props, kCFAllocatorDefault, 0)
                    == KERN_SUCCESS,
                  let dict = props?.takeRetainedValue() as? [String: Any],
                  let type = clusterType(dict["cluster-type"]),
                  let id = intValue(dict["logical-cpu-id"])
            else { continue }
            map[id] = type
        }

        // Only trust a complete, contiguous 0..<n mapping.
        guard let maxID = map.keys.max(), map.count == maxID + 1 else { return nil }
        let ncpu = sysctlInt("hw.logicalcpu") ?? map.count
        guard map.count == ncpu else { return nil }
        return (0...maxID).compactMap { map[$0] }
    }

    private static func fromSysctl() -> [CoreType] {
        let total = sysctlInt("hw.logicalcpu") ?? 1
        let perf = sysctlInt("hw.perflevel0.logicalcpu") ?? total
        let eff = max(total - perf, 0)
        return Array(repeating: .efficiency, count: eff)
            + Array(repeating: .performance, count: total - eff)
    }

    private static func clusterType(_ value: Any?) -> CoreType? {
        let s: String?
        if let d = value as? Data {
            s = String(decoding: d, as: UTF8.self)
        } else if let t = value as? String {
            s = t
        } else {
            s = nil
        }
        guard let c = s?.trimmingCharacters(in: CharacterSet(charactersIn: "\0 ")).first
        else { return nil }
        switch c {
        case "E", "e": return .efficiency
        case "P", "p": return .performance
        default: return nil
        }
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let n = value as? NSNumber { return n.intValue }
        if let d = value as? Data, !d.isEmpty {
            var v = 0
            for (i, byte) in d.prefix(8).enumerated() {
                v |= Int(byte) << (8 * i)
            }
            return v
        }
        return nil
    }

    private static func sysctlInt(_ name: String) -> Int? {
        var v: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &v, &size, nil, 0) == 0, v > 0 else { return nil }
        return Int(v)
    }
}
