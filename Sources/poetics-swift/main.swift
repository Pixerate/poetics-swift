import Foundation
import PoeticsSwiftCore

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("poetics-swift: \(message)\n".utf8))
    exit(1)
}

let arguments = CommandLine.arguments.dropFirst()
if arguments == ["--version"] {
    print(Adapter.version)
    exit(0)
}
if arguments == ["--help"] || arguments == ["-h"] {
    print("Usage: poetics-swift < request.json > response.json\n\nThe Swift adapter for Poetics. Poetics runs it: name it under \"adapters\" in .poetics/config.json.")
    exit(0)
}
if let unknown = arguments.first { fail("unknown argument \(unknown)") }

let request: AdapterRequest
do {
    request = try JSONDecoder().decode(AdapterRequest.self, from: FileHandle.standardInput.readDataToEndOfFile())
} catch {
    fail("the request on stdin is not valid: \(error)")
}
guard request.protocol == Adapter.protocolVersion else { fail("speaks protocol \(Adapter.protocolVersion), not \(request.protocol)") }
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
do {
    FileHandle.standardOutput.write(try encoder.encode(Adapter.respond(to: request)))
} catch {
    fail("could not write the response: \(error)")
}
