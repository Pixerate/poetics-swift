import XCTest
@testable import PoeticsSwiftCore

/// What is a unit, what it is called and what owns it (ADR 0026).
final class UnitTests: XCTestCase {
    func testUnitsAreWhatOtherFilesCanUse() {
        let units = read("""
        func a() {}
        private func b() {}
        fileprivate struct C { func d() {} }
        extension C { func e() {} }
        public enum F { case g }
        protocol H { func i() }
        typealias J = Int
        actor K { private func l() {}; func m() {} }
        let n = 1
        private extension K { func o() {} }
        """)
        XCTAssertEqual(units.keys.sorted(), ["F", "H", "J", "K", "K.m()", "a()"])
    }

    func testMembersAreOwnedAndStoredPropertiesAreNot() {
        let units = read("""
        class Canvas {
            var width = 1
            var watched = 2 { didSet { print(watched) } }
            private(set) var limited = 3
            var area: Int { width * 2 }
            init(width: Int) { self.width = width }
            subscript(i: Int, at j: Int) -> Int { i }
            deinit {}
            static func + (a: Canvas, b: Canvas) -> Canvas { a }
            struct Layer { func paint() {} }
        }
        """)
        XCTAssertEqual(units.keys.sorted(), ["Canvas", "Canvas.+(_:_:)", "Canvas.Layer", "Canvas.Layer.paint()", "Canvas.area", "Canvas.init(width:)", "Canvas.subscript(_:at:)"])
        XCTAssertEqual(units["Canvas.area"]?.owner, "A.swift#Canvas")
        XCTAssertEqual(units["Canvas.Layer.paint()"]?.owner, "A.swift#Canvas.Layer")
        XCTAssertNil(units["Canvas"]?.owner)
    }

    func testExtensionMembersAreOwnedByTheTypeInWhateverFileItIs() {
        let units = read(["Canvas.swift": "class Canvas {}", "Export.swift": "extension Canvas { func export() {} }\nextension Color { static var brand: Color { .red } }"])
        XCTAssertEqual(units["Export.swift#Canvas.export()"]?.owner, "Canvas.swift#Canvas")
        XCTAssertNil(units["Export.swift#Color.brand"]?.owner)
        XCTAssertEqual(units["Export.swift#Color.brand"]?.kind, .function)
    }

    func testViewsAreComponentsAndEnvironmentValuesAreContexts() {
        let units = read("""
        struct Card: View { var body: some View { Text("") } }
        struct Row {}
        extension Row: SwiftUI.View {}
        struct ThemeKey: EnvironmentKey { static let defaultValue = 1 }
        extension EnvironmentValues { @Entry var theme: Int = 1 }
        final class Box: UIView {}
        """)
        XCTAssertEqual(units["Card"]?.kind, .component)
        XCTAssertEqual(units["Card"]?.framework, .swiftui)
        XCTAssertEqual(units["Row"]?.kind, .component)
        XCTAssertEqual(units["ThemeKey"]?.kind, .context)
        XCTAssertEqual(units["EnvironmentValues.theme"]?.kind, .context)
        XCTAssertEqual(units["Box"]?.kind, .type)
        XCTAssertEqual(units["Box"]?.framework, Framework.none)
    }

    func testBranchesOfOneDeclarationAreOneUnit() {
        let text = """
        struct A {}
        #if os(iOS)
        /// Clamps.
        func clamp(_ v: Int) -> Int { v }
        #else
        func clamp(_ v: Int) -> Int { v + 1 }
        #endif
        """
        let clamp = read(text)["clamp(_:)"]!
        XCTAssertEqual([clamp.startLine, clamp.endLine], [2, 7])
        XCTAssertEqual(clamp.docs, "Clamps.")
        let edited = read(text.replacingOccurrences(of: "v + 1", with: "v + 2"))["clamp(_:)"]!
        XCTAssertNotEqual(edited.contentHash, clamp.contentHash)
        XCTAssertEqual(edited.interfaceHash, clamp.interfaceHash)
    }

    func testABlockThatHoldsOtherCodeIsNotPartOfTheUnit() {
        let units = read("#if os(iOS)\nfunc a() {}\nfunc b() {}\n#else\nfunc a() {}\n#endif")
        XCTAssertEqual([units["a()"]!.startLine, units["a()"]!.endLine], [2, 5])
        XCTAssertEqual([units["b()"]!.startLine, units["b()"]!.endLine], [3, 3])
    }

    func testMembersOfATypeRepeatedAcrossBranchesAreOneUnitEach() {
        let units = read("#if A\nstruct S { func f() {} }\n#else\nstruct S { func f() { print(1) } }\n#endif")
        XCTAssertEqual(units.keys.sorted(), ["S", "S.f()"])
    }

    func testOverloadsThatDifferOnlyInTypesAreRefusedAndReported() {
        let units = read("struct S {\n  func f(_ a: Int) {}\n  func f(_ a: String) {}\n  func f(b: Int) {}\n  func g() { f(1); f(b: 1) }\n}")
        XCTAssertEqual(units.keys.sorted(), ["S", "S.f(b:)", "S.g()"])
        XCTAssertEqual(units["S"]!.misses, ["calls S.f(_:): overloads of f differ only in types, so none is a unit"])
        XCTAssertEqual(units["S.g()"]!.links, ["calls S.f(b:)"])
        XCTAssertEqual(units["S.g()"]!.misses, ["calls f: overloads of f differ only in types"])
    }

    func testRefusedOverloadsAwayFromTheirTypeAreReportedToo() {
        let twice = "func f(_ a: Int) {}; func f(_ a: String) {}"
        let units = read(["E.swift": "extension S { \(twice) }", "S.swift": "struct S {}", "V.swift": "extension View { \(twice); func g() {} }"])
        XCTAssertEqual(units["S.swift#S"]!.misses, ["calls S.f(_:): overloads of f differ only in types, so none is a unit (E.swift:1)"])
        XCTAssertEqual(units["V.swift#View.g()"]!.misses, ["calls View.f(_:): overloads of f differ only in types, so none is a unit"])
    }

    func testExtensionsOfTypesWithShorthandNamesAreRead() {
        XCTAssertEqual(read("extension [Int] { var total: Int { 0 } }\nextension [String: Int] { func a() {} }\nextension Int? { func b() {} }").keys.sorted(), ["Array.total", "Dictionary.a()", "Optional.b()"])
    }

    func testLinesDocsAndSignatures() {
        let units = read("""
        import Foundation

        /// A surface.
        ///
        /// Records strokes.
        @MainActor
        public final class Canvas<T>: Base where T: Equatable {
            /** Draws. */
            func draw(
                _ a: Int
            ) throws -> Int { a }
            static var brand: Int { 1 }
        }
        // Not a doc comment.
        typealias Name = String
        """)
        let canvas = units["Canvas"]!
        XCTAssertEqual([canvas.startLine, canvas.endLine], [6, 13])
        XCTAssertEqual(canvas.docs, "A surface.\n\nRecords strokes.")
        XCTAssertEqual(canvas.signatureText, "@MainActor\npublic final class Canvas<T>: Base where T: Equatable")
        XCTAssertEqual(units["Canvas.draw(_:)"]?.docs, "Draws.")
        XCTAssertEqual(units["Canvas.draw(_:)"]?.signatureText, "func draw(\n        _ a: Int\n    ) throws -> Int")
        XCTAssertEqual(units["Canvas.brand"]?.signatureText, "static var brand: Int")
        XCTAssertNil(units["Name"]?.docs)
        XCTAssertEqual(units["Name"]?.signatureText, "typealias Name = String")
    }

    func testPropertiesSharingADeclarationAreToldApart() {
        let units = read("struct S { var a: Int { 1 }, b: Int { 2 } }")
        XCTAssertEqual(units.keys.sorted(), ["S", "S.a", "S.b"])
        XCTAssertNotEqual(units["S.a"]!.contentHash, units["S.b"]!.contentHash)
    }

    func testFilesThatCannotBeReadAreReportedNotEmptied() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data([0x66, 0xFF, 0xFE]).write(to: root.appendingPathComponent("Bad.swift"))
        try Data("func ok() {}".utf8).write(to: root.appendingPathComponent("Ok.swift"))
        let request = AdapterRequest(root: root.path, files: [.init(path: "Bad.swift"), .init(path: "Ok.swift"), .init(path: "Gone.swift"), .init(path: "Broken.swift", text: "func a() {}\nstruct {")])
        let files = Adapter.respond(to: request).files
        XCTAssertEqual(files.map(\.path), ["Bad.swift", "Ok.swift", "Gone.swift", "Broken.swift"])
        XCTAssertEqual(files.map(\.error), ["the file is not valid UTF-8", nil, "the file could not be read", "syntax error at line 2"])
        XCTAssertEqual(files.map { $0.units?.count }, [nil, 1, nil, nil])
    }
}
