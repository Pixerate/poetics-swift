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

    func testOverloadsThatDifferOnlyInTypesAreOneUnit() {
        let text = "/// Draws.\nfunc f(_ a: Int) {}\nfunc f(_ a: String) {}\nfunc f(b: Int) {}"
        let units = read(text)
        XCTAssertEqual(units.keys.sorted(), ["f(_:)", "f(b:)"])
        let f = units["f(_:)"]!
        XCTAssertEqual([f.startLine, f.endLine], [2, 3])
        XCTAssertEqual(f.docs, "Draws.")
        XCTAssertEqual(f.signatureText, "func f(_ a: Int)\nfunc f(_ a: String)")
    }

    func testAnEditToAnyOverloadChangesTheUnit() {
        let text = "func f(_ a: Int) {}\nfunc f(_ a: String) {}"
        let before = read(text)["f(_:)"]!
        let edited = read(text.replacingOccurrences(of: "String) {}", with: "String) { print(a) }"))["f(_:)"]!
        XCTAssertNotEqual(edited.contentHash, before.contentHash)
        XCTAssertEqual(edited.interfaceHash, before.interfaceHash)
        XCTAssertNotEqual(read(text.replacingOccurrences(of: "String", with: "Double"))["f(_:)"]!.interfaceHash, before.interfaceHash)
        XCTAssertNotEqual(read(text + "\nfunc f(_ a: Bool) {}")["f(_:)"]!.interfaceHash, before.interfaceHash)
        // Callers do not care which is written first.
        XCTAssertEqual(read("func f(_ a: String) {}\nfunc f(_ a: Int) {}")["f(_:)"]!.interfaceHash, before.interfaceHash)
    }

    func testOverloadedMembersBelongToTheirType() {
        let units = read(["E.swift": "extension S { func f(_ a: Int) {}; func f(_ a: String) {} }", "S.swift": "struct S { init(_ a: Int) {}; init(_ a: String) {}; subscript(a: Int) -> Int { a }; subscript(a: String) -> Int { 0 } }"])
        XCTAssertEqual(units.keys.sorted(), ["E.swift#S.f(_:)", "S.swift#S", "S.swift#S.init(_:)", "S.swift#S.subscript(_:)"])
        XCTAssertEqual(units["E.swift#S.f(_:)"]!.owner, "S.swift#S")
    }

    func testTheBodyOfAViewIsPartOfTheView() {
        let text = "struct Row: View { var body: some View { Text(\"a\") }; var height: Int { 1 } }\nstruct List: View { var body: some View { Row() } }"
        let units = read(text)
        XCTAssertEqual(units.keys.sorted(), ["List", "Row", "Row.height"])
        XCTAssertEqual(units["List"]!.links, ["renders Row"])
        let edited = read(text.replacingOccurrences(of: "\"a\"", with: "\"b\""))
        XCTAssertNotEqual(edited["Row"]!.contentHash, units["Row"]!.contentHash)
        XCTAssertEqual(edited["Row"]!.interfaceHash, units["Row"]!.interfaceHash)
    }

    func testTheBodyOfAnAppOrModifierIsPartOfItToo() {
        XCTAssertEqual(read("@main struct Main: App { var body: some Scene { WindowGroup {} } }\nstruct Card: ViewModifier { func body(content: Content) -> some View { content } }").keys.sorted(), ["Card", "Main"])
        XCTAssertEqual(read("struct Row { var body: some View { Text(\"\") } }\nextension Row: View {}").keys.sorted(), ["Row"])
    }

    func testABodyTheTypeDoesNotCoverIsAUnit() {
        // The type's hash covers its own declaration, not its extensions.
        XCTAssertEqual(read("struct Row {}\nextension Row: View { var body: some View { Text(\"\") } }").keys.sorted(), ["Row", "Row.body"])
        XCTAssertEqual(read("struct Mail { var body: String { \"\" } }").keys.sorted(), ["Mail", "Mail.body"])
        // Read alone, this file does not say that Row is a view.
        XCTAssertEqual(read(["A.swift": "struct Row { var body: some View { Text(\"\") } }", "B.swift": "extension Row: View {}"]).keys.sorted(), ["A.swift#Row", "A.swift#Row.body"])
    }

    func testExtensionsForDifferentElementsOverloadOneMember() {
        let units = read("extension Array where Element == Int { var total: Int { 0 } }\nextension Array where Element == String { var total: Int { 1 } }")
        XCTAssertEqual(units.keys.sorted(), ["Array.total"])
    }

    func testCallsToOverloadsAreLinked() {
        let units = read("struct S {\n  func f(_ a: Int) {}\n  func f(_ a: String) { h(); f(b: 1) }\n  func f(b: Int) {}\n  func g() { f(1); f(b: 1) }\n}\nfunc h() {}")
        XCTAssertEqual(units["S.g()"]!.links, ["calls S.f(_:)", "calls S.f(b:)"])
        XCTAssertEqual(units["S.g()"]!.misses, [])
        XCTAssertEqual(units["S.f(_:)"]!.links, ["calls S.f(b:)", "calls h()"])
    }

    func testTheResultOfOverloadsThatReturnDifferentTypesIsNotGuessed() {
        let types = "struct A { func go() {} }\nstruct B { func go() {} }\n"
        let differ = read(types + "func make(_ a: Int) -> A { A() }\nfunc make(_ a: String) -> B { B() }\nfunc use() { make(\"\").go() }")
        XCTAssertEqual(differ["use()"]!.links, ["calls make(_:)"])
        XCTAssertEqual(differ["use()"]!.misses, ["calls go: more than one unit is named go"])
        let agree = read(types + "func make(_ a: Int) -> A { A() }\nfunc make(_ a: String) -> A { A() }\nfunc use() { make(\"\").go() }")
        XCTAssertEqual(agree["use()"]!.links, ["calls A.go()", "calls make(_:)"])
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
