import SwiftSyntax
import SwiftSyntaxBuilder

/// Explicit `==` and `hash(into:)` for models whose `Hashable` conformance Swift
/// cannot synthesize: classes, and models storing `Void`, which is not `Hashable`.
extension SchemaModelSyntax {
  static func hashableMembers(
    name: String, fields: [SchemaModelGraph.Field], isClass: Bool, graph: SchemaModelGraph
  ) throws -> [MemberBlockItemSyntax] {
    let fields = try fields.map { (name: "`\($0.name)`", type: try graph.resolving($0.type)) }
    guard isClass || fields.contains(where: { containsVoid($0.type) }) else { return [] }
    // A required null has only one value, so it cannot distinguish two models.
    let compared = fields.filter { $0.type != "Void" }
    return try hashableMembers(
      name: name,
      equality: compared.map { field in
        let equal = equality(field.type, "lhs.\(raw: field.name)", "rhs.\(raw: field.name)")
        return "guard \(equal) else { return false }"
      } + ["return true"],
      hash: compared.map { field in
        "hasher.combine(\(hashable(field.type, "self.\(raw: field.name)")))"
      })
  }

  static func hashableMembers(
    name: String, branches: [SchemaModelGraph.Branch], cases: [String: String],
    graph: SchemaModelGraph
  ) throws -> [MemberBlockItemSyntax] {
    let branches = try branches.map {
      (name: "`\(cases[$0.id]!)`", type: try graph.resolving($0.type))
    }
    // A null branch has no payload; only a null nested inside a payload prevents synthesis.
    guard branches.contains(where: { $0.type != "Void" && containsVoid($0.type) }) else {
      return []
    }
    let equalities = branches.map { branch -> SwitchCaseSyntax in
      guard branch.type != "Void" else {
        return "case (.\(raw: branch.name), .\(raw: branch.name)): return true"
      }
      return """
        case (.\(raw: branch.name)(let lhs), .\(raw: branch.name)(let rhs)):
          return \(equality(branch.type, "lhs", "rhs"))
        """
    }
    let hashes = branches.enumerated().map { index, branch -> SwitchCaseSyntax in
      guard branch.type != "Void" else {
        return "case .\(raw: branch.name): hasher.combine(\(literal: index))"
      }
      return """
        case .\(raw: branch.name)(let value):
          hasher.combine(\(literal: index))
          hasher.combine(\(hashable(branch.type, "value")))
        """
    }
    return try hashableMembers(
      name: name,
      equality: [switching("(lhs, rhs)", equalities + ["default: return false"])],
      hash: [switching("self", hashes)])
  }

  private static func hashableMembers(
    name: String, equality: [CodeBlockItemSyntax], hash: [CodeBlockItemSyntax]
  ) throws -> [MemberBlockItemSyntax] {
    // Classes cannot use `Self` as a parameter type.
    let type = SchemaSyntax.label(name)
    return [
      MemberBlockItemSyntax(
        decl: try FunctionDeclSyntax(
          "public static func == (lhs: \(type), rhs: \(type)) -> Swift.Bool"
        ) { CodeBlockItemListSyntax(equality) }),
      MemberBlockItemSyntax(
        decl: try FunctionDeclSyntax("public func hash(into hasher: inout Swift.Hasher)") {
          CodeBlockItemListSyntax(hash)
        }),
    ]
  }

  private static func switching(
    _ subject: ExprSyntax, _ cases: [SwitchCaseSyntax]
  ) -> CodeBlockItemSyntax {
    CodeBlockItemSyntax(
      item: .expr(
        ExprSyntax(
          SwitchExprSyntax(
            subject: subject, cases: SwitchCaseListSyntax(cases.map { .switchCase($0) })))))
  }

  private static func equality(
    _ output: SchemaOutput, _ lhs: ExprSyntax, _ rhs: ExprSyntax
  ) -> ExprSyntax {
    let (lhs, rhs) = (hashable(output, lhs), hashable(output, rhs))
    // `==` is not associative, so comparing two presence checks needs parentheses.
    return output == .optional("Void") ? "(\(lhs)) == (\(rhs))" : "\(lhs) == \(rhs)"
  }

  /// A `Hashable` equivalent of `value`. Stored nulls differ only in whether they are
  /// present, how many there are, or which keys they have.
  private static func hashable(_ output: SchemaOutput, _ value: ExprSyntax) -> ExprSyntax {
    guard containsVoid(output) else { return value }
    switch output {
    case .optional("Void"): return "\(value) == nil"
    case .array("Void"): return "\(value).count"
    case .dictionary("Void"): return "\(value).keys.sorted()"
    case .optional(.optional(let element)):
      return "\(value).map({ \(hashable(.optional(element), "$0")) })"
    case .optional(let element): return hashable(element, "\(value)?")
    case .array(let element): return "\(value).map({ \(hashable(element, "$0")) })"
    case .dictionary(let element): return "\(value).mapValues({ \(hashable(element, "$0")) })"
    default: return value
    }
  }

  private static func containsVoid(_ output: SchemaOutput) -> Bool {
    switch output {
    case "Void": true
    case .optional(let element), .array(let element), .dictionary(let element):
      containsVoid(element)
    default: false
    }
  }
}
