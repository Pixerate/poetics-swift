import XCTest
@testable import PoeticsSwiftCore

/// Links are never guessed: one unit can be meant, or the use is recorded with its reason.
final class EdgeTests: XCTestCase {
    func testCallsResolveByNameAndLabels() {
        let units = read("""
        func clamp(_ a: Int) {}
        func clamp(_ a: Int, to b: Int = 1, then: () -> Void) {}
        class Canvas {
            func draw(_ a: Int, in b: Int) { clamp(a) }
            func draw(_ a: Int) { draw(a, in: 1); self.draw(a, in: 2) }
            func third() { clamp(1) { } }
        }
        """)
        XCTAssertEqual(units["Canvas.draw(_:in:)"]!.links, ["calls clamp(_:)"])
        XCTAssertEqual(units["Canvas.draw(_:)"]!.links, ["calls Canvas.draw(_:in:)"])
        XCTAssertEqual(units["Canvas.third()"]!.links, ["calls clamp(_:to:then:)"])
    }

    func testALocalNameHidesAUnit() {
        let units = read("func go() {}\nfunc a(go: () -> Void) { go() }\nfunc b() { let go = {}; go() }\nfunc c() { func go() {}; go() }\nfunc d(_ x: Int?) { if let go = x { print(go) }; go() }")
        for name in ["a(go:)", "b()", "c()"] { XCTAssertEqual(units[name]!.links, [], name) }
        XCTAssertEqual(units["d(_:)"]!.links, ["calls go()"])
    }

    func testMemberCallsResolveWhenTheTypeIsStated() {
        let units = read("""
        class Store { func load() {}; var client = Client(); static let shared = Store(); func next() -> Client { client } }
        struct Client { func get() {}; static func make() {} }
        class Page {
            let store: Store
            private var maybe: Store?
            func a(client: Client) { store.load(); client.get() }
            func b() { store.client.get(); maybe?.load() }
            func c() { let s = Store(); s.load(); Client.make(); Store.shared.load(); s.next().get() }
        }
        """)
        XCTAssertEqual(units["Page.a(client:)"]!.links, ["calls Client.get()", "calls Store.load()", "references-type Client"])
        XCTAssertEqual(units["Page.b()"]!.links, ["calls Client.get()", "calls Store.load()"])
        XCTAssertEqual(units["Page.c()"]!.links, ["calls Client.get()", "calls Client.make()", "calls Store.load()", "calls Store.next()", "references-type Client", "references-type Store"])
        XCTAssertEqual(units["Page"]!.links, ["references-type Store"])
    }

    func testAMemberCallOnAnUnknownTypeIsNotGuessed() {
        let units = read("class Store { func append(_ a: Int) {} }\nfunc f(_ x: [Int]) { outside().append(1); outside().other() }")
        XCTAssertEqual(units["f(_:)"]!.links, [])
        XCTAssertEqual(units["f(_:)"]!.misses, ["calls append: called on a value whose type is not known"])
    }

    func testAnAmbiguousNameIsUnresolved() {
        let units = read(["A.swift": "func render() {}", "B.swift": "func render() {}", "C.swift": "func f() { render() }"])
        XCTAssertEqual(units["C.swift#f()"]!.links, [])
        XCTAssertEqual(units["C.swift#f()"]!.misses, ["calls render: more than one unit is named render"])
    }

    func testInheritedAndExtensionMembersAreFound() {
        let units = read("""
        class Base { func start() {} }
        class Page: Base { func go() { start(); shared() } }
        protocol Runs { func run() }
        extension Runs { func shared() {}; func again() { run() } }
        extension Page: Runs { func run() {} }
        """)
        XCTAssertEqual(units["Page.go()"]!.links, ["calls Base.start()", "calls Runs.shared()"])
        XCTAssertEqual(units["Page"]!.links, ["conforms-to Base", "conforms-to Runs"])
        XCTAssertEqual(units["Runs.again()"]!.misses, ["calls run: Runs requires it, and any conforming type can implement it"])
    }

    func testTypesAreReferencedWhereverTheyAreNamed() {
        let units = read("""
        struct A {}; struct B {}; struct C {}; struct D { struct A {} ; var a: A }
        func f<B>(_ a: [A], b: B) -> Result<C, Error> { fatalError() }
        """)
        XCTAssertEqual(units["f(_:b:)"]!.links, ["references-type A", "references-type C"])
        XCTAssertEqual(units["D"]!.links, ["references-type D.A"])
    }

    func testViewsRenderViewsAndUseTheEnvironment() {
        let units = read("""
        struct Card: View { let n: Int; init(n: Int) { self.n = n }; var body: some View { Text("") } }
        final class Store {}
        extension EnvironmentValues { @Entry var theme: Int = 1 }
        struct Page: View {
            @Environment(\\.theme) private var theme
            @Environment(Store.self) private var store
            var body: some View { VStack { Card(n: 1) }.environment(\\.theme, 2) }
        }
        struct Old: View { @EnvironmentObject var store: Store; var body: some View { Text("") } }
        func make() { _ = Card(n: 2) }
        """)
        let page = units["Page"]!.links + (units["Page.body"]?.links ?? [])
        for link in ["renders Card", "calls Card.init(n:)", "uses-context EnvironmentValues.theme", "uses-context Store"] { XCTAssert(page.contains(link), link) }
        XCTAssertEqual(units["Old"]!.links.filter { $0.hasPrefix("uses") }, ["uses-context Store"])
        XCTAssertEqual(units["make()"]!.links, ["calls Card.init(n:)", "references-type Card"])
    }

    func testAPrivateHelpersUsesBelongToTheTypeThatHoldsIt() {
        let units = read("func a() {}\nfunc b() {}\nstruct S { private func p() { a() }; func q() { b() } }")
        XCTAssertEqual(units["S"]!.links, ["calls a()"])
    }
}
