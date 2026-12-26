#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import PoeticsSwiftCore

// FileHandle is not among Foundation's essentials, so standard input and output are read and written directly.
func readAll(_ descriptor: Int32) -> Data {
    var out = Data()
    var buffer = [UInt8](repeating: 0, count: 1 << 16)
    while true {
        let count = read(descriptor, &buffer, buffer.count)
        if count > 0 { out.append(contentsOf: buffer[0..<count]) } else if count == 0 || errno != EINTR { return out }
    }
}

/// False when the reader has gone.
func writeAll(_ data: Data, to descriptor: Int32) -> Bool {
    data.withUnsafeBytes { bytes in
        var sent = 0
        while sent < bytes.count {
            let count = write(descriptor, bytes.baseAddress! + sent, bytes.count - sent)
            if count >= 0 { sent += count } else if errno != EINTR { return false }
        }
        return true
    }
}

func fail(_ message: String) -> Never {
    _ = writeAll(Data("poetics-swift: \(message)\n".utf8), to: 2)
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
    request = try JSONDecoder().decode(AdapterRequest.self, from: readAll(0))
} catch {
    fail("the request on stdin is not valid: \(error)")
}
guard request.protocol == Adapter.protocolVersion else { fail("speaks protocol \(Adapter.protocolVersion), not \(request.protocol)") }
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
do {
    guard writeAll(try encoder.encode(Adapter.respond(to: request)), to: 1) else { fail("could not write the response") }
} catch {
    fail("could not write the response: \(error)")
}
