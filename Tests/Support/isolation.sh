#!/usr/bin/env bash

# Typechecks sources as one module that defaults to MainActor, like a new Xcode app target.
# Usage: typecheck_as_main_actor_module <products-directory> <file.swift>...
typecheck_as_main_actor_module() {
  local bin="$1"
  shift
  if [[ "$(swiftc -help)" != *-default-isolation* ]]; then
    echo "Skipped the MainActor-default check: it requires Swift 6.2 or later."
    return 0
  fi
  swiftc -typecheck -swift-version 6 -default-isolation MainActor \
    -I "$bin/Modules" -I "$bin" -F "$bin/PackageFrameworks" -F "$bin" "$@"
  echo "Generated code compiles in a module that defaults to MainActor."
}
