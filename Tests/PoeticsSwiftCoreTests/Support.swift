import XCTest
@testable import PoeticsSwiftCore

/// The units of files given as text, by key.
func read(_ files: [String: String], line: UInt = #line) -> [String: SwiftUnit] {
    let request = AdapterRequest(root: "/nowhere", files: files.sorted { $0.key < $1.key }.map { .init(path: $0.key, text: $0.value) })
    var out: [String: SwiftUnit] = [:]
    for file in Adapter.respond(to: request).files {
        XCTAssertNil(file.error, file.path, line: line)
        for unit in file.units ?? [] {
            XCTAssertNil(out[unit.key], "\(unit.key) is reported twice", line: line)
            out[unit.key] = unit
        }
    }
    for unit in out.values {
        XCTAssertNotEqual(unit.owner, unit.key, line: line)
        if let owner = unit.owner { XCTAssertNotNil(out[owner], "owner \(owner)", line: line) }
        for edge in unit.edges { XCTAssertNotNil(out[edge.to], "edge to \(edge.to)", line: line) }
    }
    return out
}

/// The units of one file, by name.
func read(_ text: String, line: UInt = #line) -> [String: SwiftUnit] {
    Dictionary(uniqueKeysWithValues: read(["A.swift": text], line: line).values.map { ($0.name, $0) })
}

extension SwiftUnit {
    /// `calls A.swift#b()` for each edge, sorted.
    var links: [String] { edges.map { "\($0.kind.rawValue) \($0.to.split(separator: "#")[1])" }.sorted() }
    var misses: [String] { unresolved.map { "\($0.kind.rawValue) \($0.name): \($0.reason)" } }
}
