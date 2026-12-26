import SwiftSyntax

/// Finds what one unit uses, by walking its syntax with the local names in scope. A use is an edge only when one unit
/// can be meant; anything less certain is recorded with its reason instead.
struct UseFinder {
    let index: NameIndex
    let unit: UnitDraft
    /// Nodes that belong to other units, such as a type's methods.
    let skip: Set<SyntaxIdentifier>
    let line: (Syntax) -> Int
    private(set) var edges: [SwiftUnit.Edge] = []
    private(set) var unresolved: [SwiftUnit.Unresolved] = []
    private var seen: Set<SwiftUnit.Edge> = []
    private var seenUnresolved: Set<SwiftUnit.Unresolved> = []
    /// Local names, innermost scope last, with their types where known.
    private var scopes: [[String: TypeRef?]] = [[:]]
    private var generics: Set<String> = []
    /// Whether the code being walked builds a view, so a view made in it is rendered.
    private var buildsView = false

    init(index: NameIndex, unit: UnitDraft, skip: Set<SyntaxIdentifier>, line: @escaping (Syntax) -> Int) {
        self.index = index
        self.unit = unit
        self.skip = skip
        self.line = line
    }

    /// The type whose members can be used without a prefix here.
    private func isOwn(_ node: Syntax) -> Bool { unit.declarations.contains { $0.node == node } }
    private var selfType: String? { unit.first.shape == .type ? unit.first.name : unit.first.parent }
    private var file: Int { unit.file }

    mutating func run() {
        for declaration in unit.declarations {
            collectGenerics(declaration.node)
            walk(declaration.node)
        }
        guard unit.first.shape == .type else { return }
        for (type, from) in index.types[unit.first.name]?.inherited ?? [] {
            for path in conformances(type) { record(index.type(path, from: unit.first.name, file: from), .conformsTo, name: path.joined(separator: "."), at: from == file ? Syntax(type) : unit.first.node) }
        }
    }

    /// Names of generic parameters, which stand for no declaration, from here outwards.
    private mutating func collectGenerics(_ node: Syntax) {
        var current: Syntax? = node
        while let next = current {
            if let generic = next.asProtocol(WithGenericParametersSyntax.self) { generics.formUnion(generic.genericParameterClause?.parameters.map(\.name.bareName) ?? []) }
            current = next.parent
        }
    }

    // MARK: Recording

    private mutating func record(_ found: NameIndex.Found, _ kind: EdgeKind, name: String, at node: Syntax) {
        switch found {
        case .one(let target): add(target, kind)
        case .several: miss(kind, name, "more than one unit is named \(name)", at: node)
        case .none: break
        }
    }

    private mutating func add(_ target: UnitDraft, _ kind: EdgeKind) {
        guard target !== unit else { return }
        let edge = SwiftUnit.Edge(to: target.key, kind: kind, resolution: "name")
        if seen.insert(edge).inserted { edges.append(edge) }
    }

    private mutating func miss(_ kind: EdgeKind, _ name: String, _ reason: String, at node: Syntax) {
        let use = SwiftUnit.Unresolved(kind: kind, line: line(node), name: name, reason: reason)
        if seenUnresolved.insert(use).inserted { unresolved.append(use) }
    }

    // MARK: Scopes

    private mutating func scoped(_ body: (inout UseFinder) -> Void) {
        scopes.append([:])
        body(&self)
        scopes.removeLast()
    }

    private mutating func declare(_ name: String, _ type: TypeRef? = nil) { scopes[scopes.count - 1][name] = .some(type) }

    /// Nil when no local has the name; `.some(nil)` when one does but its type is not known.
    private func local(_ name: String) -> TypeRef?? {
        for scope in scopes.reversed() { if let type = scope[name] { return .some(type) } }
        return nil
    }

    // MARK: Walking

    private mutating func walkChildren(_ node: Syntax) {
        for child in node.children(viewMode: .sourceAccurate) { walk(child) }
    }

    private mutating func walk(_ node: (some SyntaxProtocol)?) {
        guard let node else { return }
        let syntax = Syntax(node)
        if skip.contains(syntax.id) || syntax.is(TokenSyntax.self) { return }
        switch syntax.as(SyntaxEnum.self) {
        case .inheritanceClause: return  // Recorded as conforms-to, with the extensions' own.

        case .functionDecl(let function):
            if !isOwn(syntax) { declare(function.name.bareName) }
            let before = (buildsView, generics)
            generics.formUnion(function.genericParameterClause?.parameters.map(\.name.bareName) ?? [])
            buildsView = buildsView || isViewBuilder(function.attributes, function.signature.returnClause?.type)
            scoped { finder in
                finder.walk(function.attributes)
                finder.walk(function.genericParameterClause)
                finder.walk(function.signature)
                finder.walk(function.genericWhereClause)
                finder.walk(function.body)
            }
            (buildsView, generics) = before
        case .initializerDecl, .subscriptDecl, .codeBlock, .accessorDecl, .forStmt, .ifExpr, .whileStmt, .switchCase, .catchClause:
            scoped { finder in
                if case .catchClause = syntax.as(SyntaxEnum.self) { finder.declare("error") }
                if case .accessorDecl(let accessor) = syntax.as(SyntaxEnum.self) { finder.declare(accessor.parameters?.name.bareName ?? "newValue") }
                finder.walkChildren(syntax)
            }
        case .closureExpr: scoped { $0.walkChildren(syntax) }
        case .closureShorthandParameter(let parameter): declare(parameter.name.bareName)
        case .closureParameter(let parameter):
            declare((parameter.secondName ?? parameter.firstName).bareName, parameter.type.flatMap { TypeRef($0) })
            walk(parameter.type)
        case .closureCapture(let capture):
            walk(capture.initializer)
            declare(capture.name.bareName, capture.initializer.map { typeOf($0.value) } ?? local(capture.name.bareName) ?? nil)
        case .functionParameter(let parameter):
            walk(parameter.attributes)
            walk(parameter.type)
            walk(parameter.defaultValue)
            declare((parameter.secondName ?? parameter.firstName).bareName, parameter.ellipsis == nil ? TypeRef(parameter.type) : TypeRef(["Array"]))
        case .structDecl, .classDecl, .enumDecl, .actorDecl:
            // A private type inside the unit: its members are read as part of the unit.
            if !isOwn(syntax), let named = syntax.asProtocol(NamedDeclSyntax.self) { declare(named.name.bareName) }
            scoped { $0.walkChildren(syntax) }

        case .variableDecl(let variable): walkVariable(variable)
        case .optionalBindingCondition(let binding):
            walk(binding.typeAnnotation)
            walk(binding.initializer)
            guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.bareName else { return walk(binding.pattern) }
            var type = binding.typeAnnotation.flatMap { TypeRef($0.type) } ?? (binding.initializer.map { typeOf($0.value) } ?? typeOfName(name))
            type?.isOptional = false
            declare(name, type)
        case .identifierPattern(let pattern): declare(pattern.identifier.bareName)

        case .attribute(let attribute): walkAttribute(attribute)
        case .identifierType, .memberType: walkType(syntax.cast(TypeSyntax.self))
        case .functionCallExpr(let call): walkCall(call)
        case .memberAccessExpr(let access):
            guard let base = access.base else { return }
            if let path = expressionPath(ExprSyntax(access)), walkTypePath(path, at: syntax) { return }
            useMember(access.declName.baseName.bareName, on: base, arguments: nil, at: Syntax(access.declName))
            walk(base)
        case .declReferenceExpr(let reference): useName(reference.baseName.bareName, arguments: nil, at: syntax)
        case .keyPathExpr(let path): walk(path.root)
        default: walkChildren(syntax)
        }
    }

    private mutating func walkVariable(_ variable: VariableDeclSyntax) {
        walk(variable.attributes)
        for binding in variable.bindings where !skip.contains(binding.id) {
            walk(binding.typeAnnotation)
            walk(binding.initializer)
            let before = buildsView
            buildsView = buildsView || isViewBuilder(variable.attributes, binding.typeAnnotation?.type)
            scoped { $0.walk(binding.accessorBlock) }
            buildsView = before
            // A property of the type itself is looked up on the type, not as a local.
            if isOwn(Syntax(variable)) || variable.parent?.is(MemberBlockItemSyntax.self) == true { continue }
            if let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.bareName {
                declare(name, binding.typeAnnotation.map { TypeRef($0.type) } ?? binding.initializer.flatMap { typeOf($0.value) })
            } else {
                walk(binding.pattern)
            }
        }
    }

    private func isViewBuilder(_ attributes: AttributeListSyntax, _ result: TypeSyntax?) -> Bool {
        attributes.contains(name: "ViewBuilder") || result?.as(SomeOrAnyTypeSyntax.self).flatMap { typePath($0.constraint) }?.last == "View"
    }

    // MARK: Types and environment

    private mutating func walkType(_ type: TypeSyntax) {
        if let path = typePath(type) { _ = walkTypePath(path, at: Syntax(type)) }
        walkGenericArguments(type)
    }

    private mutating func walkGenericArguments(_ type: TypeSyntax) {
        if let name = type.as(IdentifierTypeSyntax.self) { walk(name.genericArgumentClause) }
        if let member = type.as(MemberTypeSyntax.self) {
            walk(member.genericArgumentClause)
            walkGenericArguments(member.baseType)
        }
    }

    /// Records a use of the type `path` names, or of the longest part of it that is a unit. False when it names none.
    private mutating func walkTypePath(_ path: [String], at node: Syntax) -> Bool {
        guard let first = path.first, !generics.contains(first), local(first) == nil else { return false }
        for length in stride(from: path.count, to: 0, by: -1) {
            let part = Array(path.prefix(length))
            let found = index.type(part, from: selfType, file: file)
            if case .none = found { continue }
            record(found, .referencesType, name: part.joined(separator: "."), at: node)
            // `Theme.current` uses the member as well as the type, unless the member is itself the type.
            if length < path.count, case .one(let target) = found { useMember(path[length], of: target.first.name, arguments: nil, at: node) }
            return true
        }
        return false
    }

    private mutating func walkAttribute(_ attribute: AttributeSyntax) {
        let name = typePath(attribute.attributeName)?.last
        if name == "Environment", case .argumentList(let arguments)? = attribute.arguments, let only = arguments.first?.expression { return useContext(only) }
        if name == "EnvironmentObject", let type = attribute.ancestorVariable?.bindings.first?.typeAnnotation?.type, let path = TypeRef(type)?.path {
            return record(index.type(path, from: selfType, file: file), .usesContext, name: path.joined(separator: "."), at: Syntax(attribute))
        }
        walk(attribute.attributeName)
        walk(attribute.arguments)
    }

    /// `\.theme` is an environment value; `Store.self` and a value are an object the environment holds by its type.
    private mutating func useContext(_ expression: ExprSyntax) {
        if let path = expression.as(KeyPathExprSyntax.self), let name = path.components.first?.component.as(KeyPathPropertyComponentSyntax.self)?.declName.baseName.bareName {
            return record(index.function("EnvironmentValues", name, arguments: nil, file: file), .usesContext, name: name, at: Syntax(expression))
        }
        let path: [String]?
        if let access = expression.as(MemberAccessExprSyntax.self), access.declName.baseName.text == "self", let base = access.base { path = expressionPath(base) } else { path = typeOf(expression)?.path }
        if let path { record(index.type(path, from: selfType, file: file), .usesContext, name: path.joined(separator: "."), at: Syntax(expression)) }
    }

    // MARK: Calls

    private mutating func walkCall(_ call: FunctionCallExprSyntax) {
        let arguments = Arguments(call.arguments, trailing: call.trailingClosure, additional: call.additionalTrailingClosures)
        var callee = call.calledExpression
        while let optional = callee.as(OptionalChainingExprSyntax.self)?.expression ?? callee.as(ForceUnwrapExprSyntax.self)?.expression { callee = optional }
        if let generic = callee.as(GenericSpecializationExprSyntax.self) {
            walk(generic.genericArgumentClause)
            callee = generic.expression
        }

        if let type = constructed(callee) {
            use(constructorOf: type, arguments: arguments, at: Syntax(callee))
        } else if let reference = callee.as(DeclReferenceExprSyntax.self) {
            useName(reference.baseName.bareName, arguments: arguments, at: Syntax(reference))
        } else if let access = callee.as(MemberAccessExprSyntax.self), let base = access.base {
            let name = access.declName.baseName.bareName
            if ["environment", "environmentObject"].contains(name), let first = call.arguments.first?.expression { useContext(first) }
            useMember(name, on: base, arguments: arguments, at: Syntax(access.declName))
            if let path = expressionPath(base), walkTypePath(path, at: Syntax(base)) {} else { walk(base) }
        } else {
            walk(callee)
        }
        walk(call.arguments)
        walk(call.trailingClosure)
        walk(call.additionalTrailingClosures)
    }

    /// The type unit `callee(…)` makes a value of, if it names one.
    private func constructed(_ callee: ExprSyntax) -> NameIndex.Found? {
        guard var path = expressionPath(callee), let first = path.first, local(first) == nil, !generics.contains(first) else { return nil }
        if path.count > 1, path.last == "init" { path.removeLast() }
        if path == ["Self"], let selfType { path = [selfType] }
        let found = index.type(path, from: selfType, file: file)
        if case .none = found { return nil }
        return found
    }

    private mutating func use(constructorOf type: NameIndex.Found, arguments: Arguments, at node: Syntax) {
        guard case .one(let target) = type else { return record(type, .referencesType, name: node.trimmedDescription, at: node) }
        add(target, target.kind == .component && buildsView ? .renders : .referencesType)
        record(index.function(target.first.name, "init", arguments: arguments, file: file), .calls, name: "\(target.first.name).init", at: node)
    }

    /// A name without a prefix: a local, then a member of the types around it, then a top-level function.
    private mutating func useName(_ name: String, arguments: Arguments?, at node: Syntax) {
        if local(name) != nil || name == "self" || name == "super" { return }
        var scope = selfType
        while let type = scope {
            switch lookUp(name, in: type, arguments: arguments) {
            case .found(let found): return record(found, .calls, name: name, at: node)
            case .other: return
            case .requirement(let owner): return miss(.calls, name, "\(owner) requires it, and any conforming type can implement it", at: node)
            case .nothing: break
            }
            scope = type.contains(".") ? type.split(separator: ".").dropLast().joined(separator: ".") : nil
        }
        // Without a call, a lone name is a top-level function only when it is passed as a value.
        let found = index.function(nil, name, arguments: arguments, file: file)
        if case .none = found {
            if arguments == nil { _ = walkTypePath([name], at: node) }
        } else {
            record(found, .calls, name: name, at: node)
        }
    }

    private mutating func useMember(_ name: String, on base: ExprSyntax, arguments: Arguments?, at node: Syntax) {
        if let path = expressionPath(base), let first = path.first, local(first) == nil, case .one(let type) = index.type(path == ["Self"] ? [selfType ?? "Self"] : path, from: selfType, file: file) {
            useMember(name, of: type.first.name, arguments: arguments, at: node)
            return
        }
        if let type = typeOf(base), !type.isOptional, let resolved = declaredName(type), useMember(name, of: resolved, arguments: arguments, at: node) { return }
        if let arguments, let reason = index.unknownMember(name, arguments: arguments) { miss(.calls, name, reason, at: node) }
    }

    /// Records a use of a member of a type whose name is known. False when the type declares no such member here.
    @discardableResult
    private mutating func useMember(_ name: String, of type: String, arguments: Arguments?, at node: Syntax) -> Bool {
        switch lookUp(name, in: type, arguments: arguments) {
        case .found(let found): record(found, .calls, name: name, at: node)
        case .requirement(let owner):
            if arguments != nil { miss(.calls, name, "\(owner) requires it, and any conforming type can implement it", at: node) }
        case .other: break
        case .nothing: return false
        }
        return true
    }

    private enum Member {
        case found(NameIndex.Found)
        /// A stored property: part of its type, not a unit.
        case other
        case requirement(String)
        case nothing
    }

    private func lookUp(_ name: String, in type: String, arguments: Arguments?) -> Member {
        for ancestor in index.ancestry(type) {
            let info = index.types[ancestor]
            if info?.stored[name] != nil { return .other }
            if info?.requirements.contains(name) == true { return .requirement(ancestor) }
            let found = index.function(ancestor, name, arguments: arguments, file: file)
            if case .none = found { continue }
            return .found(found)
        }
        return .nothing
    }

    // MARK: Types of expressions

    /// `Outer.Inner` in an expression as its parts, when every part could be a type's name.
    private func expressionPath(_ expression: ExprSyntax) -> [String]? {
        if let reference = expression.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil { return [reference.baseName.bareName] }
        if let generic = expression.as(GenericSpecializationExprSyntax.self) { return expressionPath(generic.expression) }
        if let access = expression.as(MemberAccessExprSyntax.self), let base = access.base { return expressionPath(base).map { $0 + [access.declName.baseName.bareName] } }
        return nil
    }

    /// The full name of the unit a type names, or its name as written when it is declared outside the batch.
    private func declaredName(_ type: TypeRef) -> String? {
        if type.path == ["Self"] { return selfType }
        if let first = type.path.first, generics.contains(first) { return nil }
        switch index.type(type.path, from: selfType, file: file) {
        case .one(let unit): return unit.first.name
        case .none: return type.name
        case .several: return nil
        }
    }

    private func typeOfName(_ name: String) -> TypeRef? {
        if name == "self" || name == "Self" { return selfType.map { TypeRef($0.split(separator: ".").map(String.init)) } }
        if let type = local(name) { return type }
        return selfType.flatMap { memberType(name, in: $0, arguments: nil) }
    }

    /// What the source says about an expression's type, following names, members and calls that state theirs.
    private func typeOf(_ expression: ExprSyntax) -> TypeRef? {
        switch expression.as(ExprSyntaxEnum.self) {
        case .declReferenceExpr(let reference): return typeOfName(reference.baseName.bareName)
        case .stringLiteralExpr: return TypeRef(["String"])
        case .arrayExpr: return TypeRef(["Array"])
        case .dictionaryExpr: return TypeRef(["Dictionary"])
        case .tryExpr(let wrapped):
            var type = typeOf(wrapped.expression)
            if wrapped.questionOrExclamationMark?.tokenKind == .postfixQuestionMark { type?.isOptional = true }
            return type
        case .awaitExpr(let wrapped): return typeOf(wrapped.expression)
        case .optionalChainingExpr(let wrapped): return unwrapped(typeOf(wrapped.expression))
        case .forceUnwrapExpr(let wrapped): return unwrapped(typeOf(wrapped.expression))
        case .tupleExpr(let tuple): return tuple.elements.count == 1 ? tuple.elements.first.flatMap { typeOf($0.expression) } : nil
        case .asExpr(let cast): return TypeRef(cast.type)
        case .memberAccessExpr(let access):
            guard let base = access.base else { return nil }
            if let path = expressionPath(base), let first = path.first, local(first) == nil, case .one(let type) = index.type(path, from: selfType, file: file) {
                return memberType(access.declName.baseName.bareName, in: type.first.name, arguments: nil)
            }
            guard let type = typeOf(base), !type.isOptional, let name = declaredName(type) else { return nil }
            return memberType(access.declName.baseName.bareName, in: name, arguments: nil)
        case .functionCallExpr(let call):
            if case .one(let type)? = constructed(call.calledExpression) { return TypeRef(type.first.name.split(separator: ".").map(String.init)) }
            let arguments = Arguments(call.arguments, trailing: call.trailingClosure, additional: call.additionalTrailingClosures)
            if let reference = call.calledExpression.as(DeclReferenceExprSyntax.self), local(reference.baseName.bareName) == nil {
                let name = reference.baseName.bareName
                if let type = selfType.flatMap({ memberType(name, in: $0, arguments: arguments) }) { return type }
                if case .one(let function) = index.function(nil, name, arguments: arguments, file: file) { return resultType(function) }
            }
            if let access = call.calledExpression.as(MemberAccessExprSyntax.self), let base = access.base, let type = typeOf(base), !type.isOptional, let name = declaredName(type) {
                return memberType(access.declName.baseName.bareName, in: name, arguments: arguments)
            }
            return nil
        default: return nil
        }
    }

    private func unwrapped(_ type: TypeRef?) -> TypeRef? { type.map { TypeRef($0.path) } }

    private func memberType(_ name: String, in type: String, arguments: Arguments?) -> TypeRef? {
        for ancestor in index.ancestry(type) {
            if let stored = index.types[ancestor]?.stored[name] { return stored }
            if case .one(let member) = index.function(ancestor, name, arguments: arguments, file: file) { return resultType(member) }
        }
        return nil
    }

    /// The type a function returns or a property has, when all its declarations agree.
    private func resultType(_ unit: UnitDraft) -> TypeRef? {
        let types = Set(unit.declarations.map(resultType))
        return types.count == 1 ? types.first! : nil
    }

    /// Generic results are not followed.
    private func resultType(_ declaration: Declaration) -> TypeRef? {
        if let function = declaration.node.as(FunctionDeclSyntax.self) {
            guard let type = function.signature.returnClause.flatMap({ TypeRef($0.type) }), let first = type.path.first else { return nil }
            return function.genericParameterClause?.parameters.contains { $0.name.bareName == first } == true ? nil : type
        }
        guard let variable = declaration.node.as(VariableDeclSyntax.self) else { return nil }
        return Interface.binding(of: declaration, in: variable)?.typeAnnotation.flatMap { TypeRef($0.type) }
    }
}

extension AttributeSyntax {
    /// The property the attribute is written on.
    var ancestorVariable: VariableDeclSyntax? { parent?.parent?.as(VariableDeclSyntax.self) }
}
