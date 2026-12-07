#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
source "$SRC_DIR/main.sh"

# Runs the action against the fake gh, in a directory with the file a.zip.
run_action() {
  WORK=$(mktemp -d)
  cd "$WORK" || exit 1
  echo content > a.zip
  export PATH="$TESTS_DIR/fixtures:$PATH"
  export FAKE_GH_LOG="$WORK/gh.log" GITHUB_OUTPUT="$WORK/output" GITHUB_ENV="$WORK/env"
  : > "$FAKE_GH_LOG"
  export GITHUB_REPOSITORY=o/r GITHUB_SHA=cafe123
  # the inputs, unless the test sets them
  export INPUT_REPO_TOKEN=token INPUT_DRAFT=false INPUT_PRERELEASE=false INPUT_POM_FILE=pom.xml
  export INPUT_TITLE="${INPUT_TITLE:-}" INPUT_FILES="a.zip"
  export INPUT_FORMAT_RELEASE_NOTES="${INPUT_FORMAT_RELEASE_NOTES:-true}"
  release::main > "$WORK/stdout"
}

test_a_tag_push_creates_a_release_from_the_previous_tag() {
  export GITHUB_REF=refs/tags/1.3.23 INPUT_AUTOMATIC_RELEASE_TAG=""
  run_action
  local log
  log=$(<"$FAKE_GH_LOG")
  assert_contains "$log" "compare/1.3.22...cafe123"
  assert_contains "$log" "-f tag_name=1.3.23 -f name=1.3.23 -F draft=false -F prerelease=false"
  assert_contains "$log" "name=a.zip"
  assert_not_contains "$log" "git/refs"
  assert_contains "$(<"$GITHUB_OUTPUT")" "automatic_releases_tag=1.3.23"
  assert_contains "$(<"$GITHUB_ENV")" "AUTOMATIC_RELEASES_TAG=1.3.23"
}

test_the_release_notes_are_formatted() {
  export GITHUB_REF=refs/tags/1.3.23 INPUT_AUTOMATIC_RELEASE_TAG=""
  run_action
  local body
  body=$(sed -n '/-f body=/,$p' "$FAKE_GH_LOG")
  assert_contains "$body" "## ✨ Features"
  assert_contains "$body" "[#12](https://github.com/o/r/pull/12)"
  assert_contains "$body" "### ⚙️ Runtime dependencies"
}

test_a_failed_formatting_keeps_the_generated_changelog() {
  export GITHUB_REF=refs/tags/1.3.23 INPUT_AUTOMATIC_RELEASE_TAG=""
  notes::format() { echo "partial notes"; false; echo "never printed"; }
  run_action
  local body
  body=$(sed -n '/-f body=/,$p' "$FAKE_GH_LOG")
  assert_contains "$body" "## Commits"
  assert_not_contains "$body" "partial notes"
  assert_contains "$(<"$WORK/stdout")" "::warning::Could not format the release notes"
}

test_formatting_can_be_turned_off() {
  export GITHUB_REF=refs/tags/1.3.23 INPUT_AUTOMATIC_RELEASE_TAG=""
  export INPUT_FORMAT_RELEASE_NOTES=false
  run_action
  local body
  body=$(sed -n '/-f body=/,$p' "$FAKE_GH_LOG")
  assert_contains "$body" "## Features"
  assert_contains "$body" "## Commits"
}

test_an_automatic_release_moves_its_tag_and_replaces_its_release() {
  export GITHUB_REF=refs/heads/master INPUT_AUTOMATIC_RELEASE_TAG=latest INPUT_TITLE="Development Build"
  run_action
  local log
  log=$(<"$FAKE_GH_LOG")
  assert_contains "$log" "compare/latest...cafe123"
  assert_contains "$log" "git/refs -f ref=refs/tags/latest -f sha=cafe123"
  assert_contains "$log" "--method DELETE repos/o/r/releases/99"
  assert_contains "$log" "-f name=Development Build"
}

test_a_failed_upload_is_retried_with_the_hash_in_the_name() {
  export GITHUB_REF=refs/tags/1.3.23 INPUT_AUTOMATIC_RELEASE_TAG="" FAKE_GH_REJECT_FIRST_UPLOAD=1
  run_action
  assert_equals 2 "$(grep -c 'uploads.github.com' "$FAKE_GH_LOG")"
  assert_contains "$(<"$FAKE_GH_LOG")" "name=a-"
}

test_an_untagged_event_without_automatic_tag_fails() {
  export GITHUB_REF=refs/heads/master INPUT_AUTOMATIC_RELEASE_TAG=""
  if (run_action) > /dev/null 2>&1; then fail "should have failed"; fi
}

test_the_tag_of_a_ref() {
  assert_equals "1.0" "$(release::tag_of_ref refs/tags/1.0)"
  assert_equals "v1/x" "$(release::tag_of_ref refs/tags/v1/x)"
  assert_equals "" "$(release::tag_of_ref refs/heads/master)"
}

run_tests
