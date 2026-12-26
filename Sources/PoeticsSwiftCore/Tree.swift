import SwiftSyntax

/// A normalised syntax tree: what hashes and fingerprints are taken over. Comments and formatting never reach it, and
/// neither does punctuation the shape of the tree already says.
struct Tree {
    var kind: String
    /// The text of a name, keyword, operator or literal; nil for inner nodes.
    var text: String?
    var children: [Tree] = []

    init(_ kind: String, _ children: [Tree] = []) {
        self.kind = kind
        self.children = children
    }

    init(_ kind: String, text: String) {
        self.kind = kind
        self.text = text
    }

    /// The BLAKE3 hash of the tree. Texts carry their length, so no two trees are written alike.
    var hash: String { "b3:" + Blake3.hex(bytes()) }

    func bytes(depth: Int = .max) -> [UInt8] {
        var out: [UInt8] = []
        write(to: &out, depth: depth)
        return out
    }

    private func write(to out: inout [UInt8], depth: Int) {
        out.append(contentsOf: kind.utf8)
        if depth == 0 && text == nil { return }
        if let text {
            out.append(UInt8(ascii: ":"))
            out.append(contentsOf: String(text.utf8.count).utf8)
            out.append(UInt8(ascii: ":"))
            out.append(contentsOf: text.utf8)
            return
        }
        out.append(UInt8(ascii: "("))
        for child in children {
            child.write(to: &out, depth: depth == .max ? .max : depth - 1)
            out.append(UInt8(ascii: ","))
        }
        out.append(UInt8(ascii: ")"))
    }

    /// What identity matching compares when a unit was edited as well as renamed or moved: a hash for each inner node
    /// over it and the two levels below, sorted, with repeats numbered. The same method as Poetics' TypeScript adapter,
    /// whose matching thresholds were measured on it.
    var fingerprint: [String] {
        var counts: [String: Int] = [:]
        func walk(_ node: Tree) {
            guard node.children.contains(where: { $0.text == nil || node.children.count > 0 }) else { return }
            counts[String(Blake3.hex(node.bytes(depth: 2)).prefix(16)), default: 0] += 1
            node.children.forEach(walk)
        }
        walk(self)
        return counts.flatMap { hash, count in (1...count).map { $0 == 1 ? hash : "\(hash)#\($0)" } }.sorted()
    }
}

/// Turns syntax into normalised trees, leaving out the nodes in `omit`, such as a unit's own name.
struct Normaliser {
    var omit: Set<SyntaxIdentifier> = []

    func tree(_ node: some SyntaxProtocol) -> Tree {
        let parts = visit(Syntax(node))
        return parts.count == 1 ? parts[0] : Tree("group", parts)
    }

    /// The trees `node` stands for: none for what carries no meaning, several for a list, which is inlined into its parent.
    private func visit(_ node: Syntax) -> [Tree] {
        if omit.contains(node.id) { return [] }
        if let token = node.as(TokenSyntax.self) { return leaf(token).map { [$0] } ?? [] }
        let children = node.children(viewMode: .sourceAccurate).flatMap(visit)
        if node.kind.isSyntaxCollection || Self.transparent.contains(node.kind) { return children }
        // Parentheses around one unlabelled value or type only group, which the tree already says.
        if let tuple = node.as(TupleExprSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first, only.label == nil { return visit(Syntax(only.expression)) }
        if let tuple = node.as(TupleTypeSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first, only.firstName == nil, only.ellipsis == nil { return visit(Syntax(only.type)) }
        return [Tree("\(node.kind)", children)]
    }

    /// Wrappers with one child that say nothing themselves.
    private static let transparent: Set<SyntaxKind> = [.codeBlockItem, .memberBlockItem, .expressionStmt]

    private func leaf(_ token: TokenSyntax) -> Tree? {
        switch token.tokenKind {
        case .leftBrace, .rightBrace, .leftParen, .rightParen, .leftSquare, .rightSquare, .leftAngle, .rightAngle,
             .comma, .semicolon, .colon, .period, .arrow, .stringQuote, .endOfFile, .poundEndif, .atSign:
            return nil
        case .identifier: return Tree("name", text: token.bareName)
        case .integerLiteral, .floatLiteral: return Tree("number", text: token.text.filter { $0 != "_" })
        case .keyword: return Tree("keyword", text: token.text)
        default: return Tree("token", text: token.text)
        }
    }
}

extension TokenSyntax {
    /// The token's text without the backticks that let a keyword be a name.
    var bareName: String {
        text.count > 2 && text.hasPrefix("`") && text.hasSuffix("`") ? String(text.dropFirst().dropLast()) : text
    }
}
