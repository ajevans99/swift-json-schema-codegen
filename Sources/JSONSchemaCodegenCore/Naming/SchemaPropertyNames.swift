/// Assigns distinct ASCII Swift labels to an object's ordered JSON property names.
///
/// Existing identifiers are reserved before any replacements are assigned, so an
/// arbitrary key never changes the label of an existing valid key. A `reserved` label
/// is never assigned, even to a key that already matches it. Labels remain
/// unescaped here; `SchemaSyntax` supplies the escaping required by each context.
enum SchemaPropertyNames {
  /// `Hashable` already gives every model an `Int` member with this name. A stored
  /// property sharing it is ambiguous to read and does not compile in a class.
  static let reservedModelLabels: Set<String> = ["hashValue"]

  static func labels(for names: [String], reserved: Set<String> = []) -> [String] {
    var used = Set(names.filter(isIdentifier)).union(reserved)
    var nextSuffix: [String: Int] = [:]
    return names.map { name in
      guard !isIdentifier(name) || reserved.contains(name) else { return name }
      let base = normalized(name)
      var label = base
      var suffix = nextSuffix[base] ?? 2
      while !used.insert(label).inserted {
        label = "\(base)_\(suffix)"
        suffix += 1
      }
      nextSuffix[base] = suffix
      return label
    }
  }

  private static func normalized(_ name: String) -> String {
    var label = ""
    var separator = false
    for scalar in name.unicodeScalars {
      if isContinuation(scalar) {
        if separator && !label.isEmpty { label.append("_") }
        label.unicodeScalars.append(scalar)
        separator = false
      } else {
        separator = true
      }
    }
    if label.isEmpty || label == "_" { return "property" }
    if let first = label.unicodeScalars.first, !isStart(first) {
      label = "_" + label
    }
    return label
  }

  private static func isIdentifier(_ name: String) -> Bool {
    guard name != "_", let first = name.unicodeScalars.first, isStart(first) else {
      return false
    }
    return name.unicodeScalars.dropFirst().allSatisfy(isContinuation)
  }

  private static func isStart(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 65...90, 97...122, 95: true
    default: false
    }
  }

  private static func isContinuation(_ scalar: Unicode.Scalar) -> Bool {
    isStart(scalar) || (48...57).contains(scalar.value)
  }
}
