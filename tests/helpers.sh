#!/usr/bin/env bash
# A minimal test framework: a test file defines functions named test_*, then
# sources this file and calls `run_tests`. A test fails at its first failed assertion.

# shellcheck disable=SC2034  # used by the test files
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../src" && pwd)"
# shellcheck disable=SC2034
TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

fail() {
  echo "    $*" >&2
  exit 1
}

assert_equals() {
  [[ $2 == "$1" ]] || fail "expected: $(printf '%q' "$1")
    actual:   $(printf '%q' "$2")"
}

assert_contains() {
  [[ $1 == *"$2"* ]] || fail "expected to contain: $(printf '%q' "$2")
    in: $1"
}

assert_not_contains() {
  [[ $1 != *"$2"* ]] || fail "expected not to contain: $(printf '%q' "$2")
    in: $1"
}

# Runs each test_* function of the test file in its own subshell.
run_tests() {
  local name failed=0 output
  output=$(mktemp)
  for name in $(declare -F | awk '$3 ~ /^test_/ {print $3}'); do
    if (set -e; "$name") > "$output" 2>&1; then
      echo "ok - $name"
    else
      echo "not ok - $name"
      sed 's/^/    /' "$output"
      failed=1
    fi
  done
  rm -f "$output"
  return $failed
}
