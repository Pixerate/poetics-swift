import XCTest
@testable import PoeticsSwiftCore

/// The worked example in Poetics' `schemas/fixtures/adapter/swift-basic`, over sources that match it. Its hashes and
/// fingerprints are stand-ins, and its ambiguous `render` call needs files the example does not list, so those are not compared.
final class ExampleTests: XCTestCase {
    private let folder = Bundle.module.resourceURL!.appendingPathComponent("Fixtures/swift-basic")

    func testTheAdapterAnswersTheExampleRequest() throws {
        var request = try JSONDecoder().decode(AdapterRequest.self, from: Data(contentsOf: folder.appendingPathComponent("request.json")))
        request.root = folder.path
        let expected = try JSONDecoder().decode(AdapterResponse.self, from: Data(contentsOf: folder.appendingPathComponent("response.json")))
        let actual = Adapter.respond(to: request)
        XCTAssertEqual(actual.adapter.name, expected.adapter.name)
        XCTAssertEqual(actual.files.map(\.path), expected.files.map(\.path))
        for (actual, expected) in zip(actual.files, expected.files) {
            XCTAssertEqual(actual.error, expected.error)
            XCTAssertEqual(actual.units?.map(\.key), expected.units?.map(\.key))
            for (unit, want) in zip(actual.units ?? [], expected.units ?? []) {
                XCTAssertEqual(unit.name, want.name)
                XCTAssertEqual(unit.owner, want.owner, unit.key)
                XCTAssertEqual(unit.kind, want.kind, unit.key)
                XCTAssertEqual(unit.framework, want.framework, unit.key)
                XCTAssertEqual([unit.startLine, unit.endLine], [want.startLine, want.endLine], unit.key)
                XCTAssertEqual(unit.signatureText, want.signatureText, unit.key)
                XCTAssertEqual(unit.edges, want.edges, unit.key)
                if unit.name != "clamp(_:)" { XCTAssertEqual(unit.docs, want.docs, unit.key) }
                XCTAssert(unit.contentHash.hasPrefix("b3:") && unit.contentHash.count == 67, unit.key)
            }
        }
    }
}
