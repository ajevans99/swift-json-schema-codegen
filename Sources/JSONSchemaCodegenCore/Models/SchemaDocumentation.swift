import Foundation
import OrderedJSON
import SwiftSyntax

/// Schema annotations emitted as documentation comments.
/// They never influence names, types, or validation.
struct SchemaDocumentation: Hashable {
  /// `title` and `description`, which describe a schema together.
  private var prose: [String] = []
  private var defaultValue: JSONValue?

  init() {}

  init(_ schema: JSONValue) {
    guard let object = schema.object else { return }
    prose = ["title", "description"].compactMap { object[$0]?.string }
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    defaultValue = object["default"]
  }

  /// Fills in only what this schema leaves unsaid.
  func inheriting(from other: Self) -> Self {
    var result = self
    if prose.isEmpty { result.prose = other.prose }
    result.defaultValue = defaultValue ?? other.defaultValue
    return result
  }

  func comment(includingDefault: Bool = false) throws -> Trivia {
    var paragraphs = prose
    if includingDefault, let defaultValue {
      paragraphs.append("> Schema default: " + Self.codeSpan(try defaultValue.serialized()))
    }
    guard !paragraphs.isEmpty else { return [] }
    // Text after an unmarked line break would compile as source, and a lone CR is
    // a line break in Swift. The compiler also warns about NUL, even in comments.
    let lines = paragraphs.joined(separator: "\n\n")
      .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
      .map { line in
        String(
          String.UnicodeScalarView(
            line.unicodeScalars.filter {
              $0 == "\t" || $0.properties.generalCategory != .control
            }))
      }
    return Trivia(
      pieces: lines.flatMap { line -> [TriviaPiece] in
        [.docLineComment(line.isEmpty ? "///" : "/// " + line), .newlines(1)]
      })
  }

  /// Markdown needs a fence longer than any run of backticks in the text.
  private static func codeSpan(_ text: String) -> String {
    let longestRun = text.unicodeScalars.split { $0 != "`" }.map(\.count).max() ?? 0
    let fence = String(repeating: "`", count: longestRun + 1)
    return fence + text + fence
  }
}
