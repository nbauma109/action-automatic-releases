#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
source "$SRC_DIR/lib/semver.sh"

test_parse_accepts_semantic_versions() {
  assert_equals "1.2.3" "$(semver::parse 1.2.3)"
  assert_equals "1.2.3" "$(semver::parse v1.2.3)"
  assert_equals "1.2.3-rc.1" "$(semver::parse v1.2.3-rc.1+build.5)"
}

test_parse_rejects_other_tags() {
  local tag
  for tag in latest 1.2 v1.2.3.4; do
    if semver::parse "$tag" > /dev/null; then fail "$tag should be rejected"; fi
  done
}

test_compare_orders_numbers_as_numbers() {
  assert_equals -1 "$(semver::compare 1.9.0 1.10.0)"
  assert_equals 1 "$(semver::compare 2.0.0 1.99.99)"
  assert_equals 0 "$(semver::compare 1.2.3 1.2.3)"
}

test_compare_puts_a_prerelease_before_its_release() {
  assert_equals -1 "$(semver::compare 1.0.0-rc.1 1.0.0)"
  assert_equals -1 "$(semver::compare 1.0.0-alpha 1.0.0-alpha.1)"
  assert_equals -1 "$(semver::compare 1.0.0-alpha.2 1.0.0-alpha.10)"
  assert_equals -1 "$(semver::compare 1.0.0-1 1.0.0-alpha)"
  assert_equals 1 "$(semver::compare 1.0.0-beta 1.0.0-alpha)"
}

test_latest_before_finds_the_previous_version() {
  local tags=$'1.3.1\n1.3.22\nv1.3.20\nlatest\n1.3.23\n1.4.0'
  assert_equals "1.3.22" "$(semver::latest_before 1.3.23 <<< "$tags")"
  assert_equals "1.3.23" "$(semver::latest_before 1.4.0 <<< "$tags")"
}

test_latest_before_prints_nothing_for_the_first_release() {
  assert_equals "" "$(semver::latest_before 1.0.0 <<< $'latest\n2.0.0')"
}

run_tests
