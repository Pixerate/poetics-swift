import SwiftSyntax

/// A type as far as syntax tells: the name of its declaration, and whether it is optional.
struct TypeRef: Hashable {
    var path: [String]
    var isOptional = false
    var name: String { path.joined(separator: ".") }

    init(_ path: [String], isOptional: Bool = false) {
        self.path = path
        self.isOptional = isOptional
    }

    /// Nil for types that name no single declaration, such as tuples and functions.
    init?(_ type: some TypeSyntaxProtocol) {
        if let optional = type.as(OptionalTypeSyntax.self), let wrapped = TypeRef(optional.wrappedType) {
            self.init(wrapped.path, isOptional: true)
        } else if let implicit = type.as(ImplicitlyUnwrappedOptionalTypeSyntax.self), let wrapped = TypeRef(implicit.wrappedType) {
            self.init(wrapped.path)
        } else if let some = type.as(SomeOrAnyTypeSyntax.self), let constraint = TypeRef(some.constraint) {
            self.init(constraint.path)
        } else if type.is(ArrayTypeSyntax.self) {
            self.init(["Array"])
        } else if type.is(DictionaryTypeSyntax.self) {
            self.init(["Dictionary"])
        } else if let path = typePath(type) {
            self.init(path)
        } else {
            return nil
        }
    }
}

/// The declarations that make one unit: one, or one for each `#if` branch that declares it.
final class UnitDraft {
    let file: Int
    let key: String
    var declarations: [Declaration]
    var owner: UnitDraft?
    var kind: UnitKind
    var framework: Framework = .none
    var first: Declaration { declarations[0] }

    init(file: Int, key: String, declarations: [Declaration], kind: UnitKind) {
        self.file = file
        self.key = key
        self.declarations = declarations
        self.kind = kind
    }
}

/// Everything known about one type name in the batch, gathered from its declaration and extensions in every file.
struct TypeInfo {
    var inherited: [(type: TypeSyntax, file: Int)] = []
    /// Stored properties, with their types where the source states them.
    var stored: [String: TypeRef?] = [:]
    var requirements: Set<String> = []
}

/// Declarations with one name that are not branches of an `#if`: overloads that differ only in types, which a key cannot tell apart.
struct Refused {
    var file: Int
    var name: String
    var base: String
    var parent: String?
    var parameters: [[Parameter]?]
    var line: Int
}

/// The batch's names, in dictionaries built once, so resolving a use never scans the units.
struct NameIndex {
    enum Found {
        case one(UnitDraft)
        case several
        /// Overloads differing only in types share the name.
        case refused
        case none
    }

    private var byName: [String: [UnitDraft]] = [:]
    /// Functions and properties under `parent.base`, or `base` at the top level.
    private var functions: [String: [UnitDraft]] = [:]
    private var members: [String: [UnitDraft]] = [:]
    /// The parameters of refused overloads, by the same names.
    private var refused: [String: [[Parameter]?]] = [:]
    private var refusedMembers: [String: [[Parameter]?]] = [:]
    let types: [String: TypeInfo]
    let hidden: [Set<String>]

    init(units: [UnitDraft], refused: [Refused], types: [String: TypeInfo], hidden: [Set<String>]) {
        self.types = types
        self.hidden = hidden
        for unit in units {
            byName[unit.first.name, default: []].append(unit)
            guard unit.first.shape != .type else { continue }
            functions[Self.path(unit.first.parent, unit.first.base), default: []].append(unit)
            if unit.first.parent != nil { members[unit.first.base, default: []].append(unit) }
        }
        for name in refused {
            self.refused[Self.path(name.parent, name.base), default: []] += name.parameters
            if name.parent != nil { refusedMembers[name.base, default: []] += name.parameters }
        }
    }

    private static func path(_ parent: String?, _ base: String) -> String { parent.map { "\($0).\(base)" } ?? base }

    /// The type unit named `path` as seen from inside `scope`, looking outwards as Swift does.
    func type(_ path: [String], from scope: String?, file: Int) -> Found {
        var outer = scope.map { $0.split(separator: ".").map(String.init) } ?? []
        while true {
            let name = (outer + path).joined(separator: ".")
            if hidden[file].contains(name) { return .none }
            let found = byName[name, default: []].filter { $0.first.shape == .type }
            if !found.isEmpty { return Self.pick(found, file: file) }
            if outer.isEmpty { return .none }
            outer.removeLast()
        }
    }

    /// The function or property `base` of the type named `parent`, or at the top level, that a call with `labels` can mean.
    func function(_ parent: String?, _ base: String, arguments: Arguments?, file: Int) -> Found {
        let path = Self.path(parent, base)
        let named = functions[path, default: []]
        func fits(_ parameters: [Parameter]?) -> Bool {
            guard let arguments, let parameters else { return true }
            return arguments.fit(parameters)
        }
        let fitting = named.filter { fits($0.first.parameters) }
        // A property that holds a closure can be called too, but a function with the name comes first.
        let callable = arguments == nil ? fitting : fitting.filter { $0.first.shape == .function }
        if refused[path]?.contains(where: fits) == true { return .refused }
        return Self.pick(callable.isEmpty ? fitting : callable, file: file)
    }

    /// Whether a member call on a value of unknown type could mean a unit here, and if so why it is not resolved.
    func unknownMember(_ base: String, arguments: Arguments) -> String? {
        let fitting = members[base, default: []].filter { $0.first.parameters.map(arguments.fit) ?? false }
        if fitting.count > 1 || refusedMembers[base]?.contains(where: { $0.map(arguments.fit) ?? false }) == true { return "more than one unit is named \(base)" }
        return fitting.isEmpty ? nil : "called on a value whose type is not known"
    }

    /// The names in `path`'s inheritance, nearest first, itself included. Names from outside the batch are kept: their
    /// extensions here are units too.
    func ancestry(_ name: String) -> [String] {
        var out: [String] = []
        var seen: Set<String> = []
        var queue = [name]
        while !queue.isEmpty {
            let next = queue.removeFirst()
            guard seen.insert(next).inserted else { continue }
            out.append(next)
            for (type, file) in types[next]?.inherited ?? [] {
                for path in conformances(type) {
                    if case .one(let unit) = self.type(path, from: next, file: file) { queue.append(unit.first.name) } else { queue.append(path.joined(separator: ".")) }
                }
            }
        }
        return out
    }

    private static func pick(_ units: [UnitDraft], file: Int) -> Found {
        if units.isEmpty { return .none }
        if units.count == 1 { return .one(units[0]) }
        // Swift would not compile two of one name in a module, so the one in this file is the one meant here.
        let local = units.filter { $0.file == file }
        return local.count == 1 ? .one(local[0]) : .several
    }
}

/// The protocols and superclasses a type in an inheritance clause names; `A & B` names two.
func conformances(_ type: TypeSyntax) -> [[String]] {
    if let composition = type.as(CompositionTypeSyntax.self) { return composition.elements.flatMap { conformances($0.type) } }
    return typePath(type).map { [$0] } ?? []
}

/// The arguments of a call, for telling overloads apart by label.
struct Arguments {
    enum Argument: Equatable { case labelled(String?), trailingClosure }
    var all: [Argument]

    init(_ all: [Argument]) { self.all = all }

    init(_ arguments: LabeledExprListSyntax, trailing: ClosureExprSyntax?, additional: MultipleTrailingClosureElementListSyntax) {
        all = arguments.map { .labelled($0.label?.bareName) }
        if trailing != nil { all.append(.trailingClosure) }
        all += additional.map { .labelled($0.label.bareName) }
    }

    /// Whether the arguments fill `parameters` in order, leaving out only ones with defaults.
    func fit(_ parameters: [Parameter]) -> Bool {
        func match(_ a: Int, _ p: Int) -> Bool {
            if a == all.count { return parameters[p...].allSatisfy { $0.hasDefault || $0.isVariadic } }
            if p == parameters.count { return false }
            let parameter = parameters[p]
            var fits = false
            switch all[a] {
            case .labelled(let label): fits = label == parameter.label
            // A trailing closure is written without its label.
            case .trailingClosure: fits = true
            }
            if fits {
                if match(a + 1, p + 1) { return true }
                if parameter.isVariadic {
                    var next = a + 1
                    while next < all.count, all[next] == .labelled(nil) {
                        next += 1
                        if match(next, p + 1) { return true }
                    }
                }
            }
            return (parameter.hasDefault || parameter.isVariadic) && match(a, p + 1)
        }
        return match(0, 0)
    }
}
