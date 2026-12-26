/// The adapter protocol, version 1: one request on stdin, one response on stdout (Poetics ADR 0025).
public struct AdapterRequest: Codable {
    public struct File: Codable {
        public var path: String
        /// The file as it was at a commit; without it the file is read from disk.
        public var text: String?
        public init(path: String, text: String? = nil) {
            self.path = path
            self.text = text
        }
    }

    public var `protocol`: Int
    public var root: String
    public var files: [File]
    public init(root: String, files: [File]) {
        self.protocol = Adapter.protocolVersion
        self.root = root
        self.files = files
    }
}

public struct AdapterResponse: Codable {
    public struct Identity: Codable {
        public var name: String
        public var version: String
        public var rules: Int
    }

    /// Either `units` or `error`, never both.
    public struct File: Codable {
        public var path: String
        public var units: [SwiftUnit]?
        public var error: String?
    }

    public var `protocol`: Int
    public var adapter: Identity
    public var files: [File]
}

/// A unit as the response reports it. Not called `Unit`, which Foundation uses for measurements.
public struct SwiftUnit: Codable {
    public struct Edge: Codable, Hashable {
        public var to: String
        public var kind: EdgeKind
        public var resolution: String
    }

    public struct Unresolved: Codable, Hashable {
        public var kind: EdgeKind
        public var line: Int
        public var name: String
        public var reason: String
    }

    public var key: String
    public var name: String
    public var owner: String?
    public var kind: UnitKind
    public var framework: Framework
    public var startLine: Int
    public var endLine: Int
    public var docs: String?
    public var contentHash: String
    public var interfaceHash: String
    public var fingerprint: [String]
    public var signatureText: String
    public var edges: [Edge]
    public var unresolved: [Unresolved]
}

public enum UnitKind: String, Codable { case function, component, context, type }

public enum Framework: String, Codable { case swiftui, none }

public enum EdgeKind: String, Codable {
    case renders, calls
    case usesContext = "uses-context"
    case referencesType = "references-type"
    case conformsTo = "conforms-to"
}
