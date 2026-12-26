import SwiftSyntax

/// How widely a declaration can be used. Units are the ones other files can use, so `private` and `fileprivate` are left out.
enum Access: Int, Comparable {
    case hidden, `internal`, package, `public`, open
    static func < (a: Access, b: Access) -> Bool { a.rawValue < b.rawValue }

    /// The access written on a declaration, or nil. `private(set)` limits the setter only, so it does not count.
    init?(_ modifiers: DeclModifierListSyntax) {
        for modifier in modifiers where modifier.detail == nil {
            switch modifier.name.tokenKind {
            case .keyword(.private), .keyword(.fileprivate): self = .hidden
            case .keyword(.internal): self = .internal
            case .keyword(.package): self = .package
            case .keyword(.public): self = .public
            case .keyword(.open): self = .open
            default: continue
            }
            return
        }
        return nil
    }
}

/// A parameter as callers see it.
struct Parameter {
    var label: String?
    var hasDefault: Bool
    var isVariadic: Bool
}

/// Where a declaration sits in conditional compilation: which clause of which `#if`.
struct Branch {
    var block: IfConfigDeclSyntax
    var clause: Int
}

/// One written declaration. Several with one name can make one unit, when they are branches of `#if`.
struct Declaration {
    enum Shape { case function, property, entry, type }
    var shape: Shape
    /// The full name, such as `Canvas.draw(_:in:)`.
    var name: String
    /// The last part of the name without argument labels: `draw`.
    var base: String
    /// The type it is declared in or extends, such as `Canvas`.
    var parent: String?
    var inExtension = false
    var node: Syntax
    var access: Access
    var branches: [Branch]
    var parameters: [Parameter]?
    /// The unit's own name, which its content hash leaves out.
    var ownName: SyntaxIdentifier?
}

/// A type's extension, or its own declaration: what it adds to the type's interface besides units.
struct TypePart {
    var name: String
    var inherited: [TypeSyntax]
    /// Interfaces of stored properties, enum cases and requirements other files can use.
    var members: [Tree] = []
    /// Every stored property, private ones too, with its type where the source states it.
    var stored: [String: TypeRef?] = [:]
    /// Names a protocol requires, which conforming types implement.
    var requirements: Set<String> = []
    var isExtension = false
}

/// Everything one parsed file declares.
struct FileDeclarations {
    var declarations: [Declaration] = []
    var parts: [TypePart] = []
    /// Full names of types only this file can use. Here they hide other files' types of the same name.
    var hiddenTypes: Set<String> = []
}

struct DeclarationScanner {
    private(set) var found = FileDeclarations()

    init(_ file: SourceFileSyntax) {
        for item in file.statements { scanTop(Syntax(item.item), branches: []) }
        // An extension of a type only this file can use adds nothing another file can use.
        let hidden = found.hiddenTypes
        func isHidden(_ name: String) -> Bool { hidden.contains { name == $0 || name.hasPrefix($0 + ".") } }
        found.declarations.removeAll { $0.parent.map(isHidden) ?? false }
        found.parts.removeAll { isHidden($0.name) }
    }

    private struct Scope {
        var parent: String?
        /// The access of a member that states none.
        var access: Access
        var inExtension = false
        var isProtocol = false
        var part: Int?
    }

    private mutating func scanTop(_ node: Syntax, branches: [Branch]) {
        if let block = node.as(IfConfigDeclSyntax.self) {
            for (i, clause) in block.clauses.enumerated() {
                guard case .statements(let items)? = clause.elements else { continue }
                for item in items { scanTop(Syntax(item.item), branches: branches + [Branch(block: block, clause: i)]) }
            }
            return
        }
        scan(node, in: Scope(access: .internal), branches: branches)
    }

    private mutating func scanMembers(_ members: MemberBlockItemListSyntax, in scope: Scope, branches: [Branch]) {
        for member in members {
            if let block = member.decl.as(IfConfigDeclSyntax.self) {
                for (i, clause) in block.clauses.enumerated() {
                    guard case .decls(let items)? = clause.elements else { continue }
                    scanMembers(items, in: scope, branches: branches + [Branch(block: block, clause: i)])
                }
            } else {
                scan(Syntax(member.decl), in: scope, branches: branches)
            }
        }
    }

    private mutating func scan(_ node: Syntax, in scope: Scope, branches: [Branch]) {
        func add(_ shape: Declaration.Shape, _ base: String, labels: [Parameter]? = nil, access: Access, ownName: SyntaxIdentifier?) {
            let local = base + (labels.map { "(" + $0.map { ($0.label ?? "_") + ":" }.joined() + ")" } ?? "")
            found.declarations.append(
                Declaration(
                    shape: shape, name: scope.parent.map { "\($0).\(local)" } ?? local, base: base, parent: scope.parent,
                    inExtension: scope.inExtension, node: node, access: access, branches: branches, parameters: labels, ownName: ownName))
        }

        if let type = node.asProtocol(DeclGroupSyntax.self), let named = node.asProtocol(NamedDeclSyntax.self) {
            let name = (scope.parent.map { $0 + "." } ?? "") + named.name.bareName
            let access = Access(type.modifiers) ?? scope.access
            if access == .hidden {
                found.hiddenTypes.insert(name)
                return
            }
            add(.type, named.name.bareName, access: access, ownName: named.name.id)
            found.parts.append(TypePart(name: name, inherited: inherited(type.inheritanceClause)))
            let isProtocol = node.is(ProtocolDeclSyntax.self)
            // A public type's members are internal until they say otherwise; a protocol's requirements are as open as it is.
            let inner = Scope(parent: name, access: isProtocol ? access : .internal, isProtocol: isProtocol, part: found.parts.count - 1)
            scanMembers(type.memberBlock.members, in: inner, branches: branches)
            return
        }

        if let ext = node.as(ExtensionDeclSyntax.self) {
            // `extension [Int]` extends Array, and `extension Int?` extends Optional.
            guard let extended = TypeRef(ext.extendedType) else { return }
            let path = extended.isOptional ? ["Optional"] : extended.path
            let name = path.joined(separator: ".")
            let access = Access(ext.modifiers) ?? .internal
            found.parts.append(TypePart(name: name, inherited: inherited(ext.inheritanceClause), isExtension: true))
            scanMembers(ext.memberBlock.members, in: Scope(parent: name, access: access, inExtension: true, part: found.parts.count - 1), branches: branches)
            return
        }

        if let alias = node.as(TypeAliasDeclSyntax.self) {
            let access = Access(alias.modifiers) ?? scope.access
            if access > .hidden { add(.type, alias.name.bareName, access: access, ownName: alias.name.id) }
            return
        }

        if scope.isProtocol {
            // Requirements have no body of their own: they are the protocol's interface.
            guard let part = scope.part else { return }
            found.parts[part].members.append(Interface.requirement(node))
            if let function = node.as(FunctionDeclSyntax.self) { found.parts[part].requirements.insert(function.name.bareName) }
            for binding in node.as(VariableDeclSyntax.self)?.bindings ?? [] { found.parts[part].requirements.formUnion(boundNames(binding.pattern).map(\.bareName)) }
            return
        }

        if let function = node.as(FunctionDeclSyntax.self) {
            let access = Access(function.modifiers) ?? scope.access
            guard access > .hidden else { return }
            var isOperator = false
            if case .binaryOperator = function.name.tokenKind { isOperator = true }
            if case .prefixOperator = function.name.tokenKind { isOperator = true }
            if case .postfixOperator = function.name.tokenKind { isOperator = true }
            add(.function, function.name.bareName, labels: parameters(function.signature.parameterClause, labelled: !isOperator), access: access, ownName: function.name.id)
        } else if let initialiser = node.as(InitializerDeclSyntax.self), scope.parent != nil {
            let access = Access(initialiser.modifiers) ?? scope.access
            if access > .hidden { add(.function, "init", labels: parameters(initialiser.signature.parameterClause), access: access, ownName: nil) }
        } else if let sub = node.as(SubscriptDeclSyntax.self), scope.parent != nil {
            let access = Access(sub.modifiers) ?? scope.access
            if access > .hidden { add(.function, "subscript", labels: parameters(sub.parameterClause, labelled: false), access: access, ownName: nil) }
        } else if let variable = node.as(VariableDeclSyntax.self), scope.parent != nil {
            let access = Access(variable.modifiers) ?? scope.access
            for binding in variable.bindings {
                let names = boundNames(binding.pattern)
                if let only = names.first, names.count == 1, access > .hidden, binding.isComputed {
                    add(.property, only.bareName, access: access, ownName: only.id)
                    continue
                }
                if let only = names.first, scope.inExtension, scope.parent == "EnvironmentValues", access > .hidden, variable.attributes.contains(name: "Entry") {
                    add(.entry, only.bareName, access: access, ownName: only.id)
                    continue
                }
                guard let part = scope.part else { continue }
                for name in names { found.parts[part].stored[name.bareName] = .some(storedType(binding)) }
                if access > .hidden { found.parts[part].members.append(Interface.stored(variable, binding, access: access)) }
            }
        } else if let cases = node.as(EnumCaseDeclSyntax.self), let part = scope.part {
            found.parts[part].members.append(Normaliser().tree(cases))
        }
    }

    /// The type a stored property is annotated with, or that its first value constructs, as in `var store = Store()`.
    private func storedType(_ binding: PatternBindingSyntax) -> TypeRef? {
        if let annotation = binding.typeAnnotation { return TypeRef(annotation.type) }
        guard let call = binding.initializer?.value.as(FunctionCallExprSyntax.self)?.calledExpression.as(DeclReferenceExprSyntax.self) else { return nil }
        // By convention only types start with a capital, so `makeStore()` is left unknown.
        return call.baseName.bareName.first?.isUppercase == true ? TypeRef([call.baseName.bareName]) : nil
    }

    private func inherited(_ clause: InheritanceClauseSyntax?) -> [TypeSyntax] { clause?.inheritedTypes.map(\.type) ?? [] }
}

/// The parameters of a function, or of a subscript or operator, whose plain parameter names are not labels.
func parameters(_ clause: FunctionParameterClauseSyntax, labelled: Bool = true) -> [Parameter] {
    clause.parameters.map { parameter in
        let first = parameter.firstName.bareName
        let isLabel = first != "_" && (labelled || parameter.secondName != nil)
        return Parameter(label: isLabel ? first : nil, hasDefault: parameter.defaultValue != nil, isVariadic: parameter.ellipsis != nil)
    }
}

/// `Outer.Inner` as its parts, without generic arguments; nil for types that name no single declaration.
func typePath(_ type: some TypeSyntaxProtocol) -> [String]? {
    if let name = type.as(IdentifierTypeSyntax.self) { return [name.name.bareName] }
    if let member = type.as(MemberTypeSyntax.self) { return typePath(member.baseType).map { $0 + [member.name.bareName] } }
    if let attributed = type.as(AttributedTypeSyntax.self) { return typePath(attributed.baseType) }
    return nil
}

/// The names a pattern binds.
func boundNames(_ pattern: some PatternSyntaxProtocol) -> [TokenSyntax] {
    if let name = pattern.as(IdentifierPatternSyntax.self) { return [name.identifier] }
    if let tuple = pattern.as(TuplePatternSyntax.self) { return tuple.elements.flatMap { boundNames($0.pattern) } }
    return []
}

extension PatternBindingSyntax {
    /// Whether the property runs code when read, rather than being stored. `willSet` and `didSet` only watch a stored one.
    var isComputed: Bool {
        switch accessorBlock?.accessors {
        case .getter: return true
        case .accessors(let accessors):
            return !accessors.allSatisfy { [.keyword(.willSet), .keyword(.didSet)].contains($0.accessorSpecifier.tokenKind) }
        case nil: return false
        }
    }
}

extension AttributeListSyntax {
    func first(name: String) -> AttributeSyntax? {
        for case .attribute(let attribute) in self where typePath(attribute.attributeName)?.last == name { return attribute }
        return nil
    }

    func contains(name: String) -> Bool { first(name: name) != nil }
}
