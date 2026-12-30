#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$root/Tests/Support/runtime.sh"
source "$root/Tests/Support/isolation.sh"
mkdir -p "$root/.build"
work="$root/.build/named-entry-points-$$"
mkdir "$work"
trap 'rm -rf -- "$work"' EXIT

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
expect_failure() {
  local expected="$1"
  shift
  if "$@" >"$work/stdout" 2>"$work/stderr"; then
    fail "Expected failure: $*"
  fi
  [[ ! -s "$work/stdout" ]] || fail "Failure wrote to stdout"
  grep -Fq -- "$expected" "$work/stderr" ||
    { cat "$work/stderr" >&2; fail "Missing diagnostic: $expected"; }
}

if [[ -n "${CODEGEN_BIN:-}" ]]; then
  cli="$CODEGEN_BIN"
else
  swift build --package-path "$root" --product json-schema-codegen >"$work/build.log" 2>&1 ||
    { cat "$work/build.log" >&2; fail "CLI build"; }
  cli="$(swift build --package-path "$root" --show-bin-path)/json-schema-codegen"
fi
"$cli" --help >"$work/help"
for option in --output-style --recursive-objects --unknown-properties --config; do
  grep -Fq -- "$option" "$work/help" || fail "Missing help option $option"
done
grep -Fq 'value-types' "$work/help"
grep -Fq 'immutable-classes' "$work/help"
mkdir "$work/inputs"
cat >"$work/inputs/theme.schema.json" <<'JSON'
{"type":"object","properties":{"payload":{"type":"object","properties":{"text":{"type":"string"}},"required":["text"]},"choice":{"oneOf":[{"type":"string"},{"type":"integer"}]},"status":{"type":"string","enum":["draft","in-progress","done"]}},"required":["payload","choice","status"]}
JSON
printf '%s\n' '{"type":"string"}' >"$work/inputs/other.schema.json"

expect_failure "is invalid for" "$cli" --output-directory "$work/out" --output-style named \
  "$work/inputs/theme.schema.json"
expect_failure "is invalid for" "$cli" --output-directory "$work/out" --recursive-objects classes \
  "$work/inputs/theme.schema.json"

config="$work/json-schema-codegen.json"
config_failure() {
  local json="$1" pointer="$2" diagnostic="$3"
  printf '%s\n' "$json" >"$config"
  expect_failure "$diagnostic" "$cli" --output-directory "$work/out" --config "$config" \
    "$work/inputs/theme.schema.json"
  grep -Fq "$config: #$pointer:" "$work/stderr" ||
    { cat "$work/stderr" >&2; fail "Missing configuration location $pointer"; }
  [[ ! -e "$work/out" ]] || fail "Invalid configuration created output"
}
config_failure '{"version":2}' /version 'Unsupported configuration version'
config_failure '{}' /version 'Missing required configuration key'
config_failure '{"version":"1"}' /version 'Expected to decode Int'
config_failure '{"version":true}' /version 'Expected to decode Int'
config_failure '{"version":1,"outpt":"models"}' /outpt 'Unknown configuration key'
config_failure '{"version":1,"output":null}' /output 'null'
config_failure '{"version":1,"unknownProperties":"preserve"}' /unknownProperties 'requires named-model output'
config_failure '{"version":1,"output":"models","unknownProperties":null}' /unknownProperties 'null'
config_failure '{"version":1,"output":"named"}' /output 'SchemaOutputStyle'
config_failure '{"version":1,"recursiveObjects":"immutable-classes"}' /recursiveObjects 'RecursiveObjectStrategy'
config_failure '{"version":1,"typeNames":[]}' /typeNames 'Dictionary'
config_failure '{"version":1,"output":"models","typeNames":{"#":42}}' '/typeNames/#' 'String'
config_failure '{"version":1,"output":"models","typeNames":{"#":"Bad.Name"}}' '/typeNames/#' 'ASCII Swift identifier'
config_failure '{"version":1,"output":"models","typeNames":{"":"Name"}}' '/typeNames/' 'must not be empty'
config_failure '{"version":1,"output":"models","typeNames":{"#/properties/a~2":"Name"}}' '/typeNames/#~1properties~1a~02' "invalid JSON Pointer '~' escape"
config_failure '{"version":1,"output":"models","typeNames":{"#/%QQ":"Name"}}' '/typeNames/#~1%QQ' 'valid JSON Pointer fragment'
config_failure '{"version":1,"recursiveObjects":"immutableClasses"}' /recursiveObjects 'requires named-model output'
config_failure '{"version":1,"typeNames":{"#":"Name"}}' /typeNames 'requires named-model output'

# Configuration diagnostics precede schema reads, and never partially rewrite a batch.
printf '%s\n' '{"version":2}' >"$config"
expect_failure 'Unsupported configuration version' "$cli" --config "$config" \
  --output-directory "$work/out" "$work/inputs/missing.schema.json"
printf '%s\n' '{"version":1,"output":"models","typeNames":{"#/properties/payload":"Message"}}' >"$config"
expect_failure 'Fragment-only selector' "$cli" --output-directory "$work/out" --config "$config" \
  "$work/inputs/theme.schema.json" "$work/inputs/other.schema.json"
[[ ! -e "$work/out" ]] || fail "Ambiguous configuration created output"

# Omitted flags preserve configuration; explicit flags win over configuration.
printf '%s\n' '{"version":1,"output":"models"}' >"$config"
"$cli" --config "$config" --output-directory "$work/models" "$work/inputs/theme.schema.json"
grep -Eq 'struct `?Value`?' "$work/models/ThemeSchema.generated.swift"
"$cli" --config "$config" --output-style tuples --output-directory "$work/tuples" \
  "$work/inputs/theme.schema.json"
if grep -Eq 'struct `?Value`?' "$work/tuples/ThemeSchema.generated.swift"; then
  fail "Explicit tuples flag did not override models configuration"
fi
printf '%s\n' '{"version":1,"output":"tuples"}' >"$config"
"$cli" --config "$config" --output-style models --output-directory "$work/explicit-models" \
  "$work/inputs/theme.schema.json"
cmp "$work/models/ThemeSchema.generated.swift" "$work/explicit-models/ThemeSchema.generated.swift"
printf '%s\n' '{"version":1,"output":"models","unknownProperties":"preserve"}' >"$config"
"$cli" --config "$config" --output-directory "$work/preserve" "$work/inputs/theme.schema.json"
grep -Fq 'unmodeledProperties' "$work/preserve/ThemeSchema.generated.swift"
"$cli" --config "$config" --unknown-properties discard --output-directory "$work/discard" "$work/inputs/theme.schema.json"
cmp "$work/models/ThemeSchema.generated.swift" "$work/discard/ThemeSchema.generated.swift"
printf '%s\n' '{"version":1,"output":"models"}' >"$config"
"$cli" --config "$config" --unknown-properties preserve --output-directory "$work/preserve-flag" "$work/inputs/theme.schema.json"
cmp "$work/preserve/ThemeSchema.generated.swift" "$work/preserve-flag/ThemeSchema.generated.swift"

# A target with configuration but no schemas still gets strict config validation.
printf '%s\n' '{"version":2}' >"$config"
expect_failure 'Unsupported configuration version' "$cli" _validate-config "$config" \
  --stamp "$work/stamp"
[[ ! -e "$work/stamp" ]] || fail "Invalid configuration wrote validation stamp"
printf '%s\n' '{"version":1,"output":"models"}' >"$config"
"$cli" _validate-config "$config" --stamp "$work/stamp"
[[ -f "$work/stamp" ]] || fail "Config-only validation did not run"

# Config-relative, document-qualified selectors remain independent of the invocation directory.
cat >"$config" <<'JSON'
{"version":1,"output":"models","unknownProperties":"preserve","typeNames":{"inputs/theme.schema.json#/properties/payload":"Message","inputs/theme.schema.json#/properties/choice":"Choice","inputs/theme.schema.json#/properties/status":"Lifecycle"},"caseNames":{"inputs/theme.schema.json#/properties/choice/oneOf/0":"text","inputs/theme.schema.json#/properties/status/enum/1":"working"}}
JSON
"$cli" --config "$config" --output-directory "$work/named" \
  "$work/inputs/theme.schema.json"
cp "$config" "$work/batch-config.json"
grep -Eq 'struct `?Message`?' "$work/named/ThemeSchema.generated.swift"
grep -Eq 'enum `?Choice`?' "$work/named/ThemeSchema.generated.swift"
grep -Eq 'case `?text`?\(' "$work/named/ThemeSchema.generated.swift"

# A semantic override error includes both the configuration location and schema error.
printf '%s\n' '{"version":1,"output":"models","typeNames":{"#/properties/missing":"Missing"}}' >"$config"
expect_failure 'override' "$cli" --config "$config" --output-directory "$work/out" \
  "$work/inputs/theme.schema.json"
grep -Fq "$config: #" "$work/stderr"
[[ ! -e "$work/out" ]] || fail "Unresolved override created output"

# Compile an actual external consumer of the CLI-selected public model names.
consumer="$work/Consumer"
mkdir -p "$consumer/Sources/Consumer" "$consumer/Sources/NoSchemas" \
  "$consumer/Sources/GeneratedCLI" "$consumer/Sources/PluginModels"
cp "$work/named/ThemeSchema.generated.swift" "$consumer/Sources/GeneratedCLI/"
sed 's/ThemeSchema/ThemeSchemaTuples/g' "$work/tuples/ThemeSchema.generated.swift" \
  >"$consumer/Sources/GeneratedCLI/ThemeSchemaTuples.generated.swift"
cat >"$consumer/Package.swift" <<SWIFT
// swift-tools-version: 6.1
import PackageDescription
let package = Package(
  name: "NamedEntryPointConsumer",
  platforms: [.macOS(.v14)],
  dependencies: [.package(name: "swift-json-schema-codegen", path: "$root")],
  targets: [
    .target(
      name: "GeneratedCLI",
      dependencies: [.product(name: "JSONSchemaCodegen", package: "swift-json-schema-codegen")]
    ),
    .target(
      name: "PluginModels",
      dependencies: [.product(name: "JSONSchemaCodegen", package: "swift-json-schema-codegen")],
      exclude: ["json-schema-codegen.json", "plugin.schema.json"],
      plugins: [.plugin(name: "JSONSchemaCodegenPlugin", package: "swift-json-schema-codegen")]
    ),
    .executableTarget(name: "Consumer", dependencies: ["GeneratedCLI", "PluginModels"]),
    .executableTarget(
      name: "NoSchemas",
      exclude: ["json-schema-codegen.json"],
      plugins: [.plugin(name: "JSONSchemaCodegenPlugin", package: "swift-json-schema-codegen")]
    )
  ]
)
SWIFT
plugin_config='{"version":1,"output":"models","unknownProperties":"preserve","typeNames":{"#/properties/status":"Stage"},"caseNames":{"#/properties/status/enum/1":"active"}}'
printf '%s\n' "$plugin_config" >"$consumer/Sources/PluginModels/json-schema-codegen.json"
printf '%s\n' '{"type":"object","properties":{"status":{"type":"string","enum":["queued","in-progress","done"]}},"required":["status"]}' \
  >"$consumer/Sources/PluginModels/plugin.schema.json"
printf '%s\n' 'import JSONSchemaCodegen' >"$consumer/Sources/PluginModels/PluginModels.swift"
printf '%s\n' '{"version":1,"output":"models"}' \
  >"$consumer/Sources/NoSchemas/json-schema-codegen.json"
printf '%s\n' 'print("Configuration-only target passed.")' >"$consumer/Sources/NoSchemas/main.swift"
# A malformed parent config must not be discovered implicitly.
printf '%s\n' '{"version":999}' >"$consumer/json-schema-codegen.json"
cat >"$consumer/Sources/Consumer/main.swift" <<'SWIFT'
import JSONSchemaCodegen
import GeneratedCLI
import PluginModels

func requirePublicEnum<T: RawRepresentable & Hashable & Sendable>(_ value: T)
where T.RawValue == String {
  precondition(T(rawValue: value.rawValue) == value)
}

let pluginValue: PluginSchema.Value = try PluginSchema.schema.parseAndValidate(
  instance: #"{"status":"in-progress","future":null}"#)
let pluginJSON = try PluginSchema.encodeAndValidate(pluginValue)
let expectedPlugin = try JSONValue.parse(#"{"status":"in-progress","future":null}"#)
precondition(pluginJSON == expectedPlugin)
let stage: PluginSchema.Stage = pluginValue.status
precondition(stage == .active)
precondition(Array(stage.rawValue.unicodeScalars) == Array("in-progress".unicodeScalars))
requirePublicEnum(stage)
let builtPlugin = PluginSchema.Value(status: .queued)
precondition(builtPlugin.status == .queued)
let message = ThemeSchema.Message(text: "hello")
let constructed = ThemeSchema.Value(payload: message, choice: .text("choice"), status: .working)
precondition(constructed.payload.text == "hello")
let parsed: ThemeSchema.Value = try ThemeSchema.schema.parseAndValidate(
  instance: #"{"payload":{"text":"parsed"},"choice":"yes","status":"in-progress","future":1e400}"#
)
let cliJSON = try ThemeSchema.encodeAndValidate(parsed)
let expectedCLI = try JSONValue.parse(#"{"payload":{"text":"parsed"},"choice":"yes","status":"in-progress","future":1e400}"#)
precondition(cliJSON == expectedCLI)
precondition(parsed.payload.text == "parsed")
guard case .text("yes") = parsed.choice else { fatalError("Wrong named case") }
let lifecycle: ThemeSchema.Lifecycle = parsed.status
precondition(lifecycle == .working)
requirePublicEnum(lifecycle)
precondition(ThemeSchema.Lifecycle(rawValue: "missing") == nil)
precondition(ThemeSchema.schema.schemaValue == ThemeSchemaTuples.schema.schemaValue)
for raw in ["draft", "in-progress", "done"] {
  let source = #"{"payload":{"text":"parsed"},"choice":"yes","status":""# + raw + #""}"#
  let models = try ThemeSchema.schema.parseAndValidate(instance: source)
  let tuples = try ThemeSchemaTuples.schema.parseAndValidate(instance: source)
  let legacy: String = tuples.status
  precondition(Array(models.status.rawValue.unicodeScalars) == Array(legacy.unicodeScalars))
}
// Swift 6.3.3 crashes in SILGenCleanup for redundant typed-throws `catch is` patterns.
for source in [
  #"{"payload":{"text":"parsed"},"choice":"yes","status":"missing"}"#,
  #"{"payload":{"text":"parsed"},"choice":"yes","status":null}"#,
] {
  let value = try JSONValue.parse(source)
  precondition(!ThemeSchema.schema.definition().validate(value).isValid)
  precondition(!ThemeSchemaTuples.schema.definition().validate(value).isValid)
  do {
    _ = try ThemeSchema.schema.parseAndValidate(value)
    fatalError("Named CLI enum accepted invalid input")
  } catch {
    let _: ParseAndValidateIssue = error
  }
  do {
    _ = try ThemeSchemaTuples.schema.parseAndValidate(value)
    fatalError("Tuple CLI enum accepted invalid input")
  } catch {
    let _: ParseAndValidateIssue = error
  }
}
print("Compiled CLI model names passed.")
SWIFT
use_runtime_checkout "$consumer" >"$work/runtime.log" 2>&1 ||
  { cat "$work/runtime.log" >&2; fail "Runtime checkout"; }
swift run --package-path "$consumer" --scratch-path "$root/.build/named-entry-consumer" Consumer \
  >"$work/consumer.log" 2>&1 ||
  { cat "$work/consumer.log" >&2; fail "Compiled model consumer"; }
grep -Fq 'Compiled CLI model names passed.' "$work/consumer.log"

# CLI output must also be usable away from the main actor when the module defaults to it.
cat >"$work/OffMainActor.swift" <<'SWIFT'
import JSONSchemaBuilder

nonisolated func parseOffMainActor(_ source: String) throws -> Set<ThemeSchema.Value> {
  _ = try ThemeSchemaTuples.schema.parseAndValidate(instance: source)
  return [try ThemeSchema.schema.parseAndValidate(instance: source)]
}
SWIFT
bin="$(swift build --package-path "$consumer" --scratch-path "$root/.build/named-entry-consumer" --show-bin-path)"
typecheck_as_main_actor_module "$bin" "$consumer"/Sources/GeneratedCLI/*.swift "$work/OffMainActor.swift"

# Editing the tracked target-local config regenerates the same source filename.
printf '%s\n' '{"version":1,"output":"tuples"}' \
  >"$consumer/Sources/PluginModels/json-schema-codegen.json"
if swift build --package-path "$consumer" --scratch-path "$root/.build/named-entry-consumer" \
  --product Consumer >"$work/plugin-tuples.log" 2>&1; then
  fail "Plugin did not invalidate model output after changing config to tuples"
fi
grep -Fq 'Value' "$work/plugin-tuples.log" ||
  { cat "$work/plugin-tuples.log" >&2; fail "Expected missing model Value after mode switch"; }
printf '%s\n' "$plugin_config" >"$consumer/Sources/PluginModels/json-schema-codegen.json"
swift run --package-path "$consumer" --scratch-path "$root/.build/named-entry-consumer" Consumer \
  >"$work/plugin-models.log" 2>&1 ||
  { cat "$work/plugin-models.log" >&2; fail "Plugin mode restoration"; }
grep -Fq 'Compiled CLI model names passed.' "$work/plugin-models.log"

swift run --package-path "$consumer" --scratch-path "$root/.build/named-entry-consumer" NoSchemas \
  >"$work/plugin-no-schemas.log" 2>&1 ||
  { cat "$work/plugin-no-schemas.log" >&2; fail "Plugin configuration-only target"; }
grep -Fq 'Configuration-only target passed.' "$work/plugin-no-schemas.log"
printf '%s\n' '{"version":2}' >"$consumer/Sources/NoSchemas/json-schema-codegen.json"
if swift build --package-path "$consumer" --scratch-path "$root/.build/named-entry-consumer" \
  --product NoSchemas >"$work/plugin-invalid-config.log" 2>&1; then
  fail "Plugin ignored malformed configuration in a target without schema inputs"
fi
grep -Fq 'json-schema-codegen.json: #/version:' "$work/plugin-invalid-config.log" ||
  { cat "$work/plugin-invalid-config.log" >&2; fail "Missing located plugin configuration error"; }

"$cli" --config "$work/batch-config.json" --output-directory "$work/batch" \
  "$work/inputs/other.schema.json" "$work/inputs/theme.schema.json"
"$cli" --config "$work/batch-config.json" --output-directory "$work/reordered" \
  "$work/inputs/theme.schema.json" "$work/inputs/other.schema.json"
diff -r "$work/batch" "$work/reordered"
cmp "$work/named/ThemeSchema.generated.swift" "$work/batch/ThemeSchema.generated.swift"

cat >"$work/inputs/node.schema.json" <<'JSON'
{"type":"object","properties":{"next":{"$ref":"#"}}}
JSON
printf '%s\n' '{"version":1,"output":"models","recursiveObjects":"immutableClasses"}' >"$config"
"$cli" --config "$config" --output-directory "$work/classes" "$work/inputs/node.schema.json"
grep -Eq 'final class `?Value`?' "$work/classes/NodeSchema.generated.swift"
expect_failure 'cycle' "$cli" --config "$config" --recursive-objects value-types \
  --output-directory "$work/rejected-cycle" "$work/inputs/node.schema.json"
[[ ! -e "$work/rejected-cycle" ]] || fail "Cycle error created output"

# Percent-encoded pointer characters and JSON Pointer escapes are not decoded twice.
cat >"$work/inputs/escaped.schema.json" <<'JSON'
{"$id":"https://example.com/escaped.json","type":"object","properties":{"a/b~c":{"type":"object","properties":{"text":{"type":"string"}}}}}
JSON
printf '%s\n' '{"version":1,"output":"models","typeNames":{"https://example.com/escaped.json#/properties/a%7E1b~0c":"EscapedPayload"}}' >"$config"
"$cli" --config "$config" --output-directory "$work/escaped" "$work/inputs/escaped.schema.json"
grep -Eq 'struct `?EscapedPayload`?' "$work/escaped/EscapedSchema.generated.swift"
printf '%s\n' 'Named-model entry-point checks passed.'
