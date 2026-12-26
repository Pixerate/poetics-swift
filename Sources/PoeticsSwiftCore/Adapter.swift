// Foundation's essentials only, where they come apart: the whole of it carries Unicode tables larger than the adapter.
#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import SwiftParser
import SwiftSyntax

/// Reads one batch of Swift files as one program and reports its units (Poetics ADR 0026).
public enum Adapter {
    public static let protocolVersion = 1
    public static let name = "swift"
    public static let version = "0.1.0"
    /// Raise whenever a change alters the hashes of unchanged code. `HashStabilityTests` fails when one does.
    public static let rules = 1

    public static func respond(to request: AdapterRequest) -> AdapterResponse {
        var files: [AdapterResponse.File] = []
        var sources: [Source] = []
        for file in request.files {
            do {
                let text = try file.text ?? read(file.path, root: request.root)
                sources.append(try Source(path: file.path, text: text))
                files.append(.init(path: file.path, units: []))
            } catch {
                files.append(.init(path: file.path, error: "\(error)"))
            }
        }
        let units = Batch(sources).units()
        let positions = Dictionary(files.indices.map { (files[$0].path, $0) }, uniquingKeysWith: { first, _ in first })
        for (source, found) in zip(sources, units) { files[positions[source.path]!].units = found }
        return AdapterResponse(protocol: protocolVersion, adapter: .init(name: name, version: version, rules: rules), files: files)
    }

    private static func read(_ path: String, root: String) throws -> String {
        guard let data = FileManager.default.contents(atPath: root + "/" + path) else { throw Unreadable("the file could not be read") }
        guard let text = String(bytes: data, encoding: .utf8) else { throw Unreadable("the file is not valid UTF-8") }
        return text
    }
}

struct Unreadable: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}

/// One parsed file.
struct Source {
    let path: String
    let tree: SourceFileSyntax
    let converter: SourceLocationConverter

    init(path: String, text: String) throws {
        self.path = path
        tree = Parser.parse(source: text)
        converter = SourceLocationConverter(fileName: path, tree: tree)
        // A half-read file would make the units past the error look deleted, so it is reported as not read.
        if let line = firstError(Syntax(tree)) { throw Unreadable("syntax error at line \(line)") }
    }

    private func firstError(_ node: Syntax) -> Int? {
        guard node.hasError else { return nil }
        for child in node.children(viewMode: .all) {
            if child.is(UnexpectedNodesSyntax.self) || (child.as(TokenSyntax.self)?.presence == .missing) { return line(child.positionAfterSkippingLeadingTrivia) }
            if let line = firstError(child) { return line }
        }
        return line(node.positionAfterSkippingLeadingTrivia)
    }

    func line(_ position: AbsolutePosition) -> Int { converter.location(for: position).line }
}

/// The batch's units, found in every file before any use is resolved.
struct Batch {
    private let sources: [Source]
    private var drafts: [[UnitDraft]] = []
    private var refused: [Refused] = []
    private var refusedBy: [ObjectIdentifier: [Refused]] = [:]
    private var parts: [String: [(part: TypePart, file: Int)]] = [:]
    private let index: NameIndex

    init(_ sources: [Source]) {
        self.sources = sources
        var types: [String: TypeInfo] = [:]
        var hidden: [Set<String>] = []
        for (file, source) in sources.enumerated() {
            let found = DeclarationScanner(source.tree).found
            hidden.append(found.hiddenTypes)
            for part in found.parts {
                parts[part.name, default: []].append((part, file))
                types[part.name, default: TypeInfo()].inherited += part.inherited.map { ($0, file) }
                types[part.name]!.stored.merge(part.stored) { first, _ in first }
                types[part.name]!.requirements.formUnion(part.requirements)
            }
            var order: [String] = []
            var groups: [String: [Declaration]] = [:]
            for declaration in found.declarations {
                if groups[declaration.name] == nil { order.append(declaration.name) }
                groups[declaration.name, default: []].append(declaration)
            }
            drafts.append([])
            for name in order {
                let group = groups[name]!
                if Self.areBranches(group) {
                    drafts[file].append(UnitDraft(file: file, key: "\(source.path)#\(name)", declarations: group, kind: group[0].shape == .type ? .type : .function))
                } else {
                    let first = group[0]
                    refused.append(Refused(file: file, name: name, base: first.base, parent: first.parent, parameters: group.map(\.parameters), line: source.line(first.node.positionAfterSkippingLeadingTrivia)))
                }
            }
        }
        index = NameIndex(units: drafts.flatMap { $0 }, refused: refused, types: types, hidden: hidden)
        for unit in drafts.joined() { classify(unit) }
        for name in refused {
            if let unit = reporter(of: name) { refusedBy[ObjectIdentifier(unit), default: []].append(name) }
        }
    }

    /// The unit whose unresolved list says these overloads are not units: their type, or else one beside them.
    private func reporter(of name: Refused) -> UnitDraft? {
        if let parent = name.parent, case .one(let type) = index.type([parent], from: nil, file: name.file) { return type }
        return drafts[name.file].first { $0.first.parent == name.parent } ?? drafts[name.file].first
    }

    /// Whether every two of the declarations are in different `#if` branches, so that they are one declaration written twice.
    private static func areBranches(_ group: [Declaration]) -> Bool {
        for (i, a) in group.enumerated() {
            for b in group[(i + 1)...] {
                let shared = zip(a.branches, b.branches).prefix { $0.block.id == $1.block.id && $0.clause == $1.clause }.count
                if shared == a.branches.count || shared == b.branches.count { return false }
            }
        }
        return true
    }

    private func classify(_ unit: UnitDraft) {
        if let parent = unit.first.parent, case .one(let owner) = index.type([parent], from: nil, file: unit.file), !owner.first.node.is(TypeAliasDeclSyntax.self) { unit.owner = owner }
        if unit.first.shape == .entry {
            (unit.kind, unit.framework) = (.context, .swiftui)
        } else if unit.first.shape == .type {
            // Only what the type itself names counts: ancestry would make every type refining a view-like protocol a view.
            let named = (index.types[unit.first.name]?.inherited ?? []).flatMap { conformances($0.type) }.compactMap(\.last)
            guard !unit.first.node.is(ProtocolDeclSyntax.self) else { return }
            if named.contains("View") { (unit.kind, unit.framework) = (.component, .swiftui) }
            if named.contains("EnvironmentKey") { (unit.kind, unit.framework) = (.context, .swiftui) }
        }
    }

    /// Each file's units, in the order of `sources`.
    func units() -> [[SwiftUnit]] {
        var interfaces: [ObjectIdentifier: Tree] = [:]
        var members: [ObjectIdentifier: [UnitDraft]] = [:]
        for unit in drafts.joined() { if let owner = unit.owner { members[ObjectIdentifier(owner), default: []].append(unit) } }

        func interface(_ unit: UnitDraft) -> Tree {
            if let known = interfaces[ObjectIdentifier(unit)] { return known }
            var trees = unit.declarations.map { unit.kind == .context ? Interface.context($0) : unit.first.shape == .type ? Interface.header($0) : Interface.function($0) }
            if unit.first.shape == .type && unit.kind != .context {
                trees += body(unit, members: members[ObjectIdentifier(unit)] ?? [])
            }
            let tree = trees.count == 1 ? trees[0] : Tree("union", union(trees))
            interfaces[ObjectIdentifier(unit)] = tree
            return tree
        }

        /// Stored properties in the order written, which the memberwise initialiser follows, then what extensions and members add.
        func body(_ unit: UnitDraft, members: [UnitDraft]) -> [Tree] {
            let own = (parts[unit.first.name] ?? []).filter { !$0.part.isExtension && $0.file == unit.file }
            let extended = (parts[unit.first.name] ?? []).filter(\.part.isExtension)
            var out = [Tree("stored", union(own.flatMap(\.part.members)))]
            let inherited = (own + extended).flatMap(\.part.inherited).map { Normaliser().tree($0) }
            out.append(Tree("inherits", sorted(inherited)))
            out.append(Tree("extended", sorted(extended.flatMap(\.part.members))))
            let visible = members.filter { unit.kind == .component ? $0.first.base == "init" : $0.first.access >= unit.first.access }
            // Each member's hash stands for its interface, so a type's own stays small however much it holds.
            out.append(Tree("members", sorted(visible.map { Tree("member", [Tree("name", text: String($0.first.name.dropFirst(unit.first.name.count))), Tree("hash", text: interface($0).hash)]) })))
            return out
        }

        return drafts.enumerated().map { file, units in units.map { finish($0, file: file, interface: interface($0).hash) } }
    }

    /// The trees without repeats, in the order first seen.
    private func union(_ trees: [Tree]) -> [Tree] {
        var seen: Set<[UInt8]> = []
        return trees.filter { seen.insert($0.bytes()).inserted }
    }

    private func sorted(_ trees: [Tree]) -> [Tree] {
        union(trees).map { ($0, $0.bytes()) }.sorted { $0.1.lexicographicallyPrecedes($1.1) }.map(\.0)
    }

    private func finish(_ unit: UnitDraft, file: Int, interface: String) -> SwiftUnit {
        let source = sources[file]
        let normaliser = Normaliser(omit: Set(unit.declarations.compactMap(\.ownName)).union(unit.declarations.flatMap(otherBindings)))
        let trees = unit.declarations.map { normaliser.tree($0.node) }
        let content = trees.count == 1 ? trees[0] : Tree("branches", trees)

        let written = span(unit)
        let isType = unit.first.shape == .type
        var skip = Set(unit.declarations.flatMap(otherBindings))
        if isType { for member in drafts[file] where member !== unit && member.first.name.hasPrefix(unit.first.name + ".") { skip.formUnion(member.declarations.map(memberNode)) } }
        var finder = UseFinder(index: index, unit: unit, skip: skip, line: { source.line($0.positionAfterSkippingLeadingTrivia) })
        finder.run()
        let refusals = (refusedBy[ObjectIdentifier(unit)] ?? []).map { name in
            let place = name.file == file ? "" : " (\(sources[name.file].path):\(name.line))"
            return SwiftUnit.Unresolved(kind: .calls, line: name.file == file ? name.line : source.line(written.start), name: name.name, reason: "overloads of \(name.base) differ only in types, so none is a unit\(place)")
        }
        return SwiftUnit(
            key: unit.key, name: unit.first.name, owner: unit.owner?.key, kind: unit.kind, framework: unit.framework,
            startLine: source.line(written.start), endLine: source.line(written.end), docs: unit.declarations.lazy.compactMap { documentation($0.node.leadingTrivia) }.first ?? written.block.flatMap { documentation($0.leadingTrivia) },
            contentHash: content.hash, interfaceHash: interface, fingerprint: content.fingerprint, signatureText: signature(unit.first),
            edges: finder.edges, unresolved: finder.unresolved + refusals)
    }

    /// The other names of `var a: Int { 1 }, b: Int { 2 }`, which are units of their own.
    private func otherBindings(_ declaration: Declaration) -> [SyntaxIdentifier] {
        guard let variable = declaration.node.as(VariableDeclSyntax.self), variable.bindings.count > 1, let own = Interface.binding(of: declaration, in: variable) else { return [] }
        return variable.bindings.map(\.id).filter { $0 != own.id }
    }

    /// The part of a type's syntax that is this member: its declaration, or its binding when it shares one with stored properties.
    private func memberNode(_ declaration: Declaration) -> SyntaxIdentifier {
        guard let variable = declaration.node.as(VariableDeclSyntax.self), variable.bindings.count > 1, let own = Interface.binding(of: declaration, in: variable) else { return declaration.node.id }
        return own.id
    }

    /// First declaration to last, or the whole `#if` when these declarations are all it holds.
    private func span(_ unit: UnitDraft) -> (start: AbsolutePosition, end: AbsolutePosition, block: IfConfigDeclSyntax?) {
        let start = unit.first.node.positionAfterSkippingLeadingTrivia
        let end = unit.declarations.last!.node.endPositionBeforeTrailingTrivia
        guard unit.declarations.count > 1, let block = unit.first.branches.first(where: { branch in unit.declarations.allSatisfy { $0.branches.contains { $0.block.id == branch.block.id } } })?.block else { return (start, end, nil) }
        let held = block.clauses.reduce(0) { count, clause in
            switch clause.elements {
            case .statements(let items): return count + items.count
            case .decls(let items): return count + items.count
            default: return count
            }
        }
        guard held == unit.declarations.count else { return (start, end, nil) }
        return (block.positionAfterSkippingLeadingTrivia, block.endPositionBeforeTrailingTrivia, block)
    }

    /// The declaration up to its body, as written.
    private func signature(_ declaration: Declaration) -> String {
        let node = declaration.node
        var end = node.endPositionBeforeTrailingTrivia
        if let body = node.asProtocol(WithOptionalCodeBlockSyntax.self)?.body {
            end = body.positionAfterSkippingLeadingTrivia
        } else if let group = node.asProtocol(DeclGroupSyntax.self) {
            end = group.memberBlock.positionAfterSkippingLeadingTrivia
        } else if let block = node.as(SubscriptDeclSyntax.self)?.accessorBlock {
            end = block.positionAfterSkippingLeadingTrivia
        } else if let variable = node.as(VariableDeclSyntax.self), variable.bindings.count == 1, let block = variable.bindings.first?.accessorBlock {
            end = block.positionAfterSkippingLeadingTrivia
        }
        let start = node.positionAfterSkippingLeadingTrivia
        let bytes = node.syntaxTextBytes
        let text = String(decoding: bytes[(start.utf8Offset - node.position.utf8Offset)..<(end.utf8Offset - node.position.utf8Offset)], as: UTF8.self)
        return text.trimmed
    }

    /// The doc comment directly above a declaration, without its comment marks.
    private func documentation(_ trivia: Trivia) -> String? {
        var lines: [String] = []
        for piece in trivia {
            switch piece {
            case .docLineComment(let text): lines.append(String(text.dropFirst(3)).trimmed)
            case .docBlockComment(let text):
                lines = text.dropFirst(3).dropLast(2).split(separator: "\n", omittingEmptySubsequences: false).map {
                    let line = $0.trimmed
                    return line.hasPrefix("*") ? line.dropFirst().trimmed : line
                }
            // A blank line ends a doc comment that belongs to nothing.
            case .newlines(let count) where count > 1: lines = []
            default: break
            }
        }
        let text = lines.joined(separator: "\n").trimmed
        return text.isEmpty ? nil : text
    }
}

extension StringProtocol {
    /// Without whitespace and line breaks at either end.
    var trimmed: String {
        guard let first = firstIndex(where: { !$0.isWhitespace }), let last = lastIndex(where: { !$0.isWhitespace }) else { return "" }
        return String(self[first...last])
    }
}
