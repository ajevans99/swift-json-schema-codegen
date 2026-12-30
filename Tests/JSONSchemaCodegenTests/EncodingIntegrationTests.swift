import JSONSchemaCodegen
import Testing

@Schema(
  #"""
  {"type":"object","properties":{
    "font-size":{"type":"integer","minimum":1},
    "contact":{"type":["string","null"]},
    "status":{"oneOf":[{"type":"string"},{"type":"integer"}]}
  },"required":["font-size","status"]}
  """#,
  output: .models, unknownProperties: .preserve)
private enum EncodableSettings {}

@Schema(#"{"type":"number"}"#, output: .models)
private enum EncodableNumber {}

@Schema(
  ##"{"type":["object","null"],"properties":{"value":{"type":"integer"},"next":{"$ref":"#"}},"required":["value","next"]}"##,
  output: .models, recursiveObjects: .immutableClasses)
private enum EncodableList {}

struct EncodingIntegrationTests {
  @Test func exactShapeAndPresenceRoundTrip() throws {
    for source in [
      #"{"font-size":12,"status":"bold","extra":1e400}"#,
      #"{"font-size":12,"status":3,"contact":null,"extra":1e-400}"#,
      #"{"font-size":12,"status":"bold","contact":"email","extra":123456789012345678901234567890}"#,
    ] {
      let input = try JSONValue.parse(source)
      let model = try EncodableSettings.schema.parseAndValidate(input)
      let encoded = try EncodableSettings.encodeAndValidate(model)
      #expect(encoded == input)
      #expect(
        encoded.object?["extra"]?.numberLiteral?.rawValue
          == input.object?["extra"]?.numberLiteral?.rawValue)
      #expect(try EncodableSettings.schema.parseAndValidate(encoded) == model)
    }
  }

  @Test func constructedInvalidModelsAreRejectedOnlyByValidation() throws {
    let invalid = EncodableSettings.Value(font_size: 0, status: .string("bold"))
    let encoded = try EncodableSettings.encode(invalid)
    #expect(encoded.object?["font-size"] == .integer(0))
    #expect(throws: ParseAndValidateIssue.self) {
      try EncodableSettings.encodeAndValidate(invalid)
    }
    #expect(throws: (any Error).self) {
      try EncodableSettings.encode(
        .init(
          font_size: 12, status: .string("bold"),
          unmodeledProperties: ["contact": .null]))
    }
  }

  @Test func finiteNumbersAndRecursiveValues() throws {
    #expect(try EncodableNumber.encode(1.25) == .number(1.25))
    #expect(throws: (any Error).self) { try EncodableNumber.encode(.infinity) }
    #expect(throws: (any Error).self) { try EncodableNumber.encode(.nan) }
    let input = try JSONValue.parse(#"{"value":1,"next":{"value":2,"next":null}}"#)
    let model = try EncodableList.schema.parseAndValidate(input)
    #expect(try EncodableList.encodeAndValidate(model) == input)
    #expect(try EncodableList.encode(nil) == .null)
  }
}
