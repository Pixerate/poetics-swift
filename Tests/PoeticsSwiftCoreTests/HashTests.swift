import XCTest
@testable import PoeticsSwiftCore

final class HashTests: XCTestCase {
    private func one(_ text: String, _ name: String) -> SwiftUnit { read(text)[name]! }

    func testFormattingAndCommentsChangeNothing() {
        let a = one("func f(_ a: Int) -> Int { return (a + 1_000) }", "f(_:)")
        let b = one("// x\nfunc f(\n  _ a: Int // y\n) -> Int {\n  return a + 1000;\n}", "f(_:)")
        XCTAssertEqual(a.contentHash, b.contentHash)
        XCTAssertEqual(a.interfaceHash, b.interfaceHash)
        XCTAssertEqual(a.fingerprint, b.fingerprint)
    }

    func testARenameKeepsTheContentHash() {
        XCTAssertEqual(one("func f() { g() }", "f()").contentHash, one("func h() { g() }", "h()").contentHash)
        XCTAssertEqual(one("struct A { var x = 1 }", "A").contentHash, one("struct B { var x = 1 }", "B").contentHash)
        XCTAssertEqual(one("extension Int { var a: Int { 1 } }", "Int.a").contentHash, one("extension Int { var b: Int { 1 } }", "Int.b").contentHash)
    }

    func testMeaningfulEditsChangeTheContentHash() {
        let base = "func f(a: Int) -> Int { var s = \"x\"; if a > 1 { return -a }; return a }"
        for (from, to) in [("var s", "let s"), ("\"x\"", "\"y\""), ("> 1", "< 1"), ("-a", "+a"), ("> 1", "> 2"), ("return a }", "return s }")] {
            XCTAssertNotEqual(one(base, "f(a:)").contentHash, one(base.replacingOccurrences(of: from, with: to), "f(a:)").contentHash, "\(from) → \(to)")
        }
    }

    func testWhatCallersDependOnIsTheInterface() {
        let base = one("func f(a: Int, b: Int = 1) -> Int { a }", "f(a:b:)").interfaceHash
        for same in ["func f(a x: Int, b: Int = 2) -> Int { x + 1 }", "@inlinable func f(a: Int, b: Int = 1) -> Int { a }", "internal func f(a: Int, b: Int = 1) -> Int { a }"] {
            XCTAssertEqual(one(same, "f(a:b:)").interfaceHash, base, same)
        }
        for other in [
            "func f(a: Int, b: Int) -> Int { a }", "func f(a: String, b: Int = 1) -> Int { a }", "func f(a: Int, b: Int = 1) -> Int? { a }",
            "func f(a: Int, b: Int = 1) throws -> Int { a }", "func f(a: Int, b: Int = 1) async -> Int { a }", "public func f(a: Int, b: Int = 1) -> Int { a }",
            "@MainActor func f(a: Int, b: Int = 1) -> Int { a }", "@discardableResult func f(a: Int, b: Int = 1) -> Int { a }",
            "func f(a: inout Int, b: Int = 1) -> Int { a }", "func f<T>(a: Int, b: Int = 1) -> Int { a }",
        ] {
            XCTAssertNotEqual(one(other, "f(a:b:)").interfaceHash, base, other)
        }
    }

    func testATypesInterfaceIsItsHeaderStoredPropertiesAndMembers() {
        let base = "struct S { var x: Int; private var y = 1; func f() { print(1) } }"
        let hash = one(base, "S").interfaceHash
        for (from, to) in [("print(1)", "print(2)"), ("private var y = 1", "private var z = 2")] {
            XCTAssertEqual(one(base.replacingOccurrences(of: from, with: to), "S").interfaceHash, hash, to)
        }
        for (from, to) in [("x: Int", "x: String"), ("var x", "let x"), ("func f()", "func f() throws"), ("struct S", "struct S: Equatable"), ("struct S", "class S"), ("func f()", "func g()")] {
            XCTAssertNotEqual(one(base.replacingOccurrences(of: from, with: to), "S").interfaceHash, hash, to)
        }
    }

    func testAnExtensionInAnotherFileChangesTheTypesInterfaceButNotItsContent() {
        let alone = read(["S.swift": "struct S {}", "E.swift": "extension S {}"])["S.swift#S"]!
        let extended = read(["S.swift": "struct S {}", "E.swift": "extension S { func f() {} }"])["S.swift#S"]!
        XCTAssertNotEqual(alone.interfaceHash, extended.interfaceHash)
        XCTAssertEqual(alone.contentHash, extended.contentHash)
    }

    func testAViewsInterfaceIsWhatAParentPassesIn() {
        let base = "struct V: View { let title: String; @State private var on = false; var body: some View { Text(title) }; func tap() {} }"
        let hash = one(base, "V").interfaceHash
        XCTAssertEqual(one(base.replacingOccurrences(of: "func tap()", with: "func press(_ a: Int)"), "V").interfaceHash, hash)
        XCTAssertNotEqual(one(base.replacingOccurrences(of: "let title: String", with: "let title: Int"), "V").interfaceHash, hash)
        XCTAssertNotEqual(one(base.replacingOccurrences(of: "func tap() {}", with: "init(a: Int) {}"), "V").interfaceHash, hash)
    }

    func testAContextsInterfaceIsItsValueType() {
        let entry = { (text: String) in self.one("extension EnvironmentValues { @Entry var theme: \(text) }", "EnvironmentValues.theme").interfaceHash }
        XCTAssertEqual(entry("Int = 1"), entry("Int = 2"))
        XCTAssertNotEqual(entry("Int = 1"), entry("Double = 1"))
        let key = { (text: String) in self.one("struct K: EnvironmentKey { static let defaultValue: \(text) }", "K").interfaceHash }
        XCTAssertEqual(key("Int = 1"), key("Int = 2"))
        XCTAssertNotEqual(key("Int = 1"), key("Double = 1"))
    }

    func testProtocolRequirementsAreItsInterface() {
        XCTAssertNotEqual(one("protocol P { func a() }", "P").interfaceHash, one("protocol P { func a() throws }", "P").interfaceHash)
    }

    /// Similarity matching needs 8 entries and scores the share two versions have in common (Poetics' identity.ts).
    func testFingerprintsAreLargeEnoughToMatchAnEditedFunction() {
        let body = "let total = items.map { $0 * 2 }.reduce(0, +); if total > 10 { print(total) }; return total"
        let before = Set(one("func f(_ items: [Int]) -> Int { \(body) }", "f(_:)").fingerprint)
        let after = Set(one("func g(_ items: [Int]) -> Int { \(body.replacingOccurrences(of: "> 10", with: "> 20")) }", "g(_:)").fingerprint)
        XCTAssertGreaterThanOrEqual(before.count, 8)
        XCTAssertGreaterThan(Double(before.intersection(after).count) / Double(before.union(after).count), 0.65)
        XCTAssertEqual(one("func f() { a(b); a(b) }", "f()").fingerprint.filter { $0.contains("#") }.isEmpty, false)
    }

    /// Hashes are stored in people's repositories. If this fails and the change is meant, raise `Adapter.rules` with it.
    func testHashesStayTheSameBetweenVersions() {
        let unit = one("struct Brush {\n  var width: Double\n  func area(of n: Int = 1) throws -> Double { width * Double(n) }\n}\n", "Brush")
        XCTAssertEqual(unit.contentHash, "b3:bed3d0bec87ab4ece2b30f7f9eea2c4b88cf21512d386f3f02cb1f2ec54637e9")
        XCTAssertEqual(unit.interfaceHash, "b3:4acabbf70c81da17f12d12ccbb0d37076d8b042e638f887715b6a94e5f9ce13b")
        XCTAssertEqual(Adapter.rules, 1)
    }
}
