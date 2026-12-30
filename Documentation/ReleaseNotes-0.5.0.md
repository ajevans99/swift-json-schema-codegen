# 0.5.0 (draft)

## Named models are bidirectional

- Named models conform to Hashable and Sendable. Tuple mode is unchanged.
- All named-schema entry points generate nonisolated `encode(_:) throws -> JSONValue`
  and `encodeAndValidate(_:) throws -> JSONValue` using the same semantic mapping
  as the shared-schema API. The latter validates the reconstructed JSON before
  returning it. The caller chooses serialization or transport.
- Macro, CLI, and SwiftPM build-plugin configuration can opt into preserving
  unmodeled JSON object properties. The default remains discard.

## Migration and limitations

Regenerate checked-in output. Parsed named-model typed extras no longer contain
required-only keys represented by a modeled field; their original JSON Schema
constraints still apply. Constructed duplicate keys continue to throw instead
of overwriting fields. Tuple behavior is unchanged. Custom type-name overrides
must not conflict with the new reserved encoding member names.

Encoding uses original JSON keys, union payloads, and missing-versus-null
semantics, not synthesized Codable. It cannot recover unknown fields discarded
by an earlier projection or precision previously lost from typed Int/Double
values. Raw JSONValue preserves exact number tokens. Codable synthesis is
intentionally not added. Shared models still expose per-root encode functions.

The runtime remains on published swift-json-schema 0.16.0 until the upcoming
compiled validator API is released and tested in a separate integration.
