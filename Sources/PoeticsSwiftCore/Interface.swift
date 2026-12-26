import SwiftSyntax

/// What callers of a declaration depend on. Names of parameters inside the body, default values and the body itself are
/// left out; that a default exists is kept, since callers rely on it.
enum Interface {
    /// Attributes that change how code is compiled, not how it is called.
    private static let ignoredAttributes: Set<String> = [
        "inlinable", "inline", "usableFromInline", "objc", "objcMembers", "nonobjc", "optimize", "IBAction", "IBOutlet", "IBInspectable", "IBDesignable",
    ]
    private static let ignoredModifiers: Set<TokenKind> = [
        .keyword(.private), .keyword(.fileprivate), .keyword(.internal), .keyword(.package), .keyword(.public), .keyword(.open), .keyword(.override), .keyword(.lazy),
    ]

    static func function(_ declaration: Declaration) -> Tree {
        let node = declaration.node
        var out = [Tree("access", text: "\(declaration.access)")]
        if let function = node.as(FunctionDeclSyntax.self) {
            out += modifiers(function.modifiers) + attributes(function.attributes) + optional(function.genericParameterClause)
            out += signature(function.signature, labels: declaration.parameters ?? []) + optional(function.genericWhereClause)
        } else if let initialiser = node.as(InitializerDeclSyntax.self) {
            out += modifiers(initialiser.modifiers) + attributes(initialiser.attributes) + optional(initialiser.optionalMark) + optional(initialiser.genericParameterClause)
            out += signature(initialiser.signature, labels: declaration.parameters ?? []) + optional(initialiser.genericWhereClause)
        } else if let sub = node.as(SubscriptDeclSyntax.self) {
            out += modifiers(sub.modifiers) + attributes(sub.attributes) + optional(sub.genericParameterClause)
            out += parameters(sub.parameterClause, labels: declaration.parameters ?? []) + optional(sub.returnClause) + optional(sub.genericWhereClause)
            out += accessors(sub.accessorBlock)
        } else if let variable = node.as(VariableDeclSyntax.self), let binding = binding(of: declaration, in: variable) {
            out += modifiers(variable.modifiers) + attributes(variable.attributes) + optional(binding.typeAnnotation) + accessors(binding.accessorBlock)
        }
        return Tree("interface", out)
    }

    /// The value type of an environment entry or key: its annotation, or the default its type is inferred from.
    static func context(_ declaration: Declaration) -> Tree {
        let access = Tree("access", text: "\(declaration.access)")
        if let variable = declaration.node.as(VariableDeclSyntax.self), let binding = binding(of: declaration, in: variable) {
            return Tree("interface", [access] + valueType(binding))
        }
        guard let group = declaration.node.asProtocol(DeclGroupSyntax.self) else { return Tree("interface", [access]) }
        var value: [Tree] = []
        for member in group.memberBlock.members {
            if let alias = member.decl.as(TypeAliasDeclSyntax.self), alias.name.bareName == "Value" { value = [Normaliser().tree(alias.initializer.value)] }
            if value.isEmpty, let variable = member.decl.as(VariableDeclSyntax.self) {
                for binding in variable.bindings where boundNames(binding.pattern).first?.bareName == "defaultValue" { value = valueType(binding) }
            }
        }
        return Tree("interface", [access] + value)
    }

    /// The header of a type: everything but its name and its members.
    static func header(_ declaration: Declaration) -> Tree {
        var out = [Tree("access", text: "\(declaration.access)")]
        let node = declaration.node
        if let alias = node.as(TypeAliasDeclSyntax.self) {
            return Tree("interface", out + attributes(alias.attributes) + optional(alias.genericParameterClause) + [Normaliser().tree(alias.initializer)] + optional(alias.genericWhereClause))
        }
        guard let group = node.asProtocol(DeclGroupSyntax.self) else { return Tree("interface", out) }
        out.append(Tree("introducer", text: group.introducer.text))
        out += modifiers(group.modifiers) + attributes(group.attributes)
        if let generic = node.asProtocol(WithGenericParametersSyntax.self) { out += optional(generic.genericParameterClause) + optional(generic.genericWhereClause) }
        if let proto = node.as(ProtocolDeclSyntax.self) { out += optional(proto.primaryAssociatedTypeClause) + optional(proto.genericWhereClause) }
        return Tree("interface", out)
    }

    /// A stored property: its type, or the value its type is inferred from, and whether callers may leave it out.
    static func stored(_ variable: VariableDeclSyntax, _ binding: PatternBindingSyntax, access: Access) -> Tree {
        var out = [Tree("access", text: "\(access)"), Tree("introducer", text: variable.bindingSpecifier.text), Normaliser().tree(binding.pattern)]
        out += modifiers(variable.modifiers) + attributes(variable.attributes) + valueType(binding)
        if binding.initializer != nil { out.append(Tree("default")) }
        return Tree("stored", out)
    }

    static func requirement(_ node: Syntax) -> Tree {
        guard let function = node.as(FunctionDeclSyntax.self) else { return Normaliser().tree(node) }
        var out = [Tree("name", text: function.name.bareName)]
        out += modifiers(function.modifiers) + attributes(function.attributes) + optional(function.genericParameterClause)
        out += signature(function.signature, labels: PoeticsSwiftCore.parameters(function.signature.parameterClause)) + optional(function.genericWhereClause)
        return Tree("requirement", out)
    }

    static func binding(of declaration: Declaration, in variable: VariableDeclSyntax) -> PatternBindingSyntax? {
        variable.bindings.first { boundNames($0.pattern).contains { $0.id == declaration.ownName } }
    }

    private static func valueType(_ binding: PatternBindingSyntax) -> [Tree] {
        if let type = binding.typeAnnotation { return [Normaliser().tree(type.type)] }
        // `defaultValue` can be computed; its annotation is then required, so a value here is an initialiser.
        return binding.initializer.map { [Tree("inferred", [Normaliser().tree($0.value)])] } ?? []
    }

    private static func signature(_ signature: FunctionSignatureSyntax, labels: [Parameter]) -> [Tree] {
        parameters(signature.parameterClause, labels: labels) + optional(signature.effectSpecifiers) + optional(signature.returnClause)
    }

    private static func parameters(_ clause: FunctionParameterClauseSyntax, labels: [Parameter]) -> [Tree] {
        zip(clause.parameters, labels).map { parameter, label in
            var out = [Tree("label", text: label.label ?? "_"), Normaliser().tree(parameter.type)]
            out += attributes(parameter.attributes) + modifiers(parameter.modifiers)
            if label.isVariadic { out.append(Tree("variadic")) }
            if label.hasDefault { out.append(Tree("default")) }
            return Tree("parameter", out)
        }
    }

    /// What reading and writing a property allows: a setter, and the effects of its getter.
    private static func accessors(_ block: AccessorBlockSyntax?) -> [Tree] {
        guard case .accessors(let accessors)? = block?.accessors else { return [] }
        var out: [Tree] = []
        for accessor in accessors {
            switch accessor.accessorSpecifier.tokenKind {
            case .keyword(.get): out += optional(accessor.effectSpecifiers)
            case .keyword(.set), .keyword(._modify): out.append(Tree("settable"))
            default: break
            }
        }
        return out
    }

    private static func modifiers(_ list: DeclModifierListSyntax) -> [Tree] {
        // `private(set)` changes what callers can do, so a modifier with a detail is always kept.
        list.filter { $0.detail != nil || !ignoredModifiers.contains($0.name.tokenKind) }.map { Normaliser().tree($0) }
    }

    private static func attributes(_ list: AttributeListSyntax) -> [Tree] {
        list.compactMap { element in
            if case .attribute(let attribute) = element, let name = typePath(attribute.attributeName)?.last, ignoredAttributes.contains(name) { return nil }
            return Normaliser().tree(element)
        }
    }

    private static func optional(_ node: (some SyntaxProtocol)?) -> [Tree] { node.map { [Normaliser().tree($0)] } ?? [] }
}
