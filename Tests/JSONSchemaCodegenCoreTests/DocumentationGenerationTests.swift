import CustomDump
import Foundation
import JSONSchemaCodegenCore
import SwiftParser
import SwiftSyntax
import Testing

/// Generated source as the compiler sees it, without comments.
func sourceTokens(_ source: String) -> [String] {
  Parser.parse(source: source).tokens(viewMode: .sourceAccurate).map(\.text)
}

struct DocumentationGenerationTests {
  private func models(_ source: String, typeNames: [String: String] = [:]) throws -> [String] {
    try SchemaGenerator(options: .init(output: .models, names: .init(typeNames: typeNames)))
      .generate(source).declarations
  }

  /// Comments and the public names they precede, without types, bodies, or indentation.
  private func outline(_ declarations: [String]) -> String {
    let names = ["public struct", "public enum", "public typealias", "public let", "case `"]
    return declarations.joined(separator: "\n")
      .replacingOccurrences(of: "nonisolated ", with: "").split(separator: "\n")
      .map { $0.drop { $0 == " " } }
      .compactMap { line in
        if line.hasPrefix("///") { return line }
        return names.contains(where: line.hasPrefix) ? line.prefix { $0 != ":" } : nil
      }
      .joined(separator: "\n")
  }

  @Test func annotationsDescribeTypesAndProperties() throws {
    let source = #"""
      {"title":"Font","description":"Styling for one label.\r\nSizes are in points.\n","type":"object",
       "properties":{
         "family":{"title":"Font family.","type":"string","default":"sans-serif"},
         "size":{"description":"Point size.","type":"number","default":12.50},
         "sample":{"type":"string","default":"`x`"},
         "style":{"title":"","description":"  ","type":"string"}},
       "additionalProperties":{"type":"integer","description":"Custom metrics.","default":0}}
      """#
    expectNoDifference(
      outline(try models(source)),
      """
      /// Font
      ///
      /// Styling for one label.
      /// Sizes are in points.
      public struct `Value`
      /// Font family.
      ///
      /// > Schema default: `"sans-serif"`
      public let `family`
      /// Point size.
      ///
      /// > Schema default: `12.50`
      public let `size`
      /// > Schema default: ``"`x`"``
      public let `sample`
      public let `style`
      /// Custom metrics.
      public let `additionalProperties`
      """)
  }

  @Test func propertyAnnotationsNeverRelabelSharedTypes() throws {
    let source = ##"""
      {"type":"object",
       "$defs":{
         "Font":{"type":"object","description":"Any font.","default":{}},
         "Plain":{"type":"object"}},
       "properties":{
         "body":{"$ref":"#/$defs/Font"},
         "footer":{"$ref":"#/$defs/Font","default":{"size":9}},
         "header":{"$ref":"#/$defs/Font","description":"Header font."},
         "first":{"$ref":"#/$defs/Plain","description":"First plain."},
         "second":{"$ref":"#/$defs/Plain"},
         "third":{"$ref":"#/$defs/Plain","description":"Third plain."}}}
      """##
    expectNoDifference(
      outline(try models(source)),
      """
      /// Any font.
      public struct `Font`
      public struct `Plain`
      public struct `Value`
      /// Any font.
      ///
      /// > Schema default: `{}`
      public let `body`
      /// Any font.
      ///
      /// > Schema default: `{"size":9}`
      public let `footer`
      /// Header font.
      ///
      /// > Schema default: `{}`
      public let `header`
      /// First plain.
      public let `first`
      public let `second`
      /// Third plain.
      public let `third`
      """)
  }

  @Test func refinementsOverrideInheritedAnnotations() throws {
    let source = ##"""
      {"type":"object",
       "$defs":{
         "Pet":{"type":"object","description":"Any pet.","properties":{
           "name":{"type":"string","description":"Pet name."},
           "tag":{"type":"string","description":"Pet tag."}}},
         "Dog":{"properties":{"name":{"description":"Dog name."}},"allOf":[{"$ref":"#/$defs/Pet"}]}},
       "properties":{
         "cat":{"allOf":[{"$ref":"#/$defs/Pet"},{"properties":{"name":{"description":"Cat name."}}}]},
         "dog":{"$ref":"#/$defs/Dog"},
         "fish":{"$ref":"#/$defs/Pet","properties":{"name":{"description":"Fish name."}}},
         "puppy":{"$ref":"#/$defs/Dog","required":["name"]}}}
      """##
    expectNoDifference(
      outline(try models(source)),
      """
      public struct `Cat`
      /// Cat name.
      public let `name`
      /// Pet tag.
      public let `tag`
      /// Any pet.
      public struct `Dog`
      /// Dog name.
      public let `name`
      /// Pet tag.
      public let `tag`
      /// Any pet.
      public struct `Fish`
      /// Fish name.
      public let `name`
      /// Pet tag.
      public let `tag`
      /// Any pet.
      public struct `Puppy`
      /// Dog name.
      public let `name`
      /// Pet tag.
      public let `tag`
      public struct `Value`
      public let `cat`
      /// Any pet.
      public let `dog`
      /// Any pet.
      public let `fish`
      /// Any pet.
      public let `puppy`
      """)
  }

  @Test func unionCasesUseOnlyTheirOwnAnnotations() throws {
    let source = #"""
      {"type":"array","description":"Text styles.","items":{"type":"object","properties":{
        "size":{"description":"Point size.","type":["string","number"]},
        "slant":{"description":"Font slant.","enum":["italic"]},
        "weight":{"description":"Font weight.",
          "oneOf":[{"type":"string","description":"A keyword."},{"type":"integer"}]}}}}
      """#
    expectNoDifference(
      outline(try models(source)),
      """
      /// Text styles.
      public typealias Value = [`Item`]
      public struct `Item`
      /// Point size.
      public let `size`
      /// Font slant.
      public let `slant`
      /// Font weight.
      public let `weight`
      /// Point size.
      public enum `Size`
      case `string`(String)
      case `number`(Double)
      /// Font slant.
      public enum `Slant`
      case `italic`
      /// Font weight.
      public enum `Weight`
      /// A keyword.
      case `string`(String)
      case `integer`(Int)
      """)
    let tuples = try SchemaGenerator().generate(source).declarations
    #expect(tuples.contains { $0.contains("enum Union1") })
    #expect(!tuples.joined().contains("///"))
  }

  @Test(arguments: [
    #"""
    {"type":"object","description":"An event.","properties":{"id":{"type":"string"}},
     "oneOf":[{"description":"Created.","required":["at"]},{"required":["by"]}]}
    """#,
    #"""
    {"description":"An event.","allOf":[
      {"oneOf":[{"description":"Created.","required":["at"]},{"required":["by"]}]},
      {"type":"object","description":"Shared fields.","properties":{"id":{"type":"string"}}}]}
    """#,
  ])
  func unionPayloadsIgnoreSiblingAnnotations(source: String) throws {
    let declarations = try models(
      source, typeNames: ["#/oneOf/0": "Created", "#/oneOf/1": "Deleted"])
    expectNoDifference(
      outline(declarations.map { $0.replacingOccurrences(of: "public let", with: "") }),
      """
      /// Created.
      public struct `Created`
      public struct `Deleted`
      /// An event.
      public enum `Value`
      /// Created.
      case `created`(`Created`)
      case `deleted`(`Deleted`)
      """)
  }

  @Test func rootNamesUseTheRootAnnotations() throws {
    let single = try models(
      ##"""
      {"$defs":{"Item":{"type":"object","description":"One item."}},
       "$ref":"#/$defs/Item","description":"The item to create."}
      """##)
    expectNoDifference(
      outline(single),
      """
      /// The item to create.
      public struct `Value`
      """)
    let source = ##"""
      {"$defs":{"Item":{"type":"object","description":"One item."}},
       "create":{"$ref":"#/$defs/Item","description":"The item to create."},
       "list":{"type":"array","items":{"$ref":"#/$defs/Item"},"description":"Every item."}}
      """##
    let result = try SchemaGenerator().generateShared(
      document: .init(
        source: source, retrievalURI: URL(string: "https://example.com/items.json")!),
      schemaPointers: ["/create", "/list"], rootNames: ["Create", "List"])
    expectNoDifference(
      outline(result.declarations),
      """
      /// One item.
      public struct `Item`
      /// The item to create.
      public typealias Create = `Item`
      /// Every item.
      public typealias List = [`Item`]
      """)
  }

  @Test(arguments: ["\n", "\r", "\r\n", "\u{B}", "\u{C}", "\u{85}", "\u{2028}", "\u{2029}"])
  func annotationTextCannotBecomeSource(lineBreak: String) throws {
    func generated(_ text: String) throws -> String {
      let schema: [String: Any] = [
        "type": "object", "title": text, "description": text,
        "properties": [
          "name": ["type": "string", "description": text, "default": text],
          "choice": ["oneOf": [["type": "string", "description": text], ["type": "integer"]]],
        ],
      ]
      let json = try JSONSerialization.data(withJSONObject: schema, options: .sortedKeys)
      return try models(String(decoding: json, as: UTF8.self)).joined(separator: "\n")
    }
    let hostile = try generated(
      ["Safe.", "}", "public let injected = 1", "\0*/ end"].joined(separator: lineBreak))
    expectNoDifference(sourceTokens(hostile), sourceTokens(try generated("Safe.")))
    #expect(!hostile.unicodeScalars.contains("\0"))
  }
}
