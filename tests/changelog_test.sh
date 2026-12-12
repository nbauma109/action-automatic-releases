#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
source "$SRC_DIR/lib/log.sh"
source "$SRC_DIR/lib/github.sh"
source "$SRC_DIR/lib/changelog.sh"

SEP="$GITHUB_FIELD_SEPARATOR"
COMMIT_URL="https://github.com/o/r/commit"

# the pull requests of the commits: the commit "aaaaaaa1" belongs to #12
github::list_pull_requests() {
  [[ $1 == aaaaaaa1* ]] && printf '12%shttps://github.com/o/r/pull/12\n' "$SEP"
  return 0
}

# Prints a commit as github::list_commits does: sha, url, author, header, breaking, bot
commit() {
  printf '%s%s%s/%s%s%s%s%s%s%s%s%s\n' "$1" "$SEP" "$COMMIT_URL" "$1" "$SEP" "Dev" "$SEP" "$2" "$SEP" "${3:-false}" "$SEP" "${4:-false}"
}

test_the_skip_ci_commits_of_bots_are_left_out() {
  changelog::generate <<< "$(commit a000001 'chore: publish [skip ci]' false true; commit a000002 'fix: (bot) output [skip ci]';
      commit a000003 'chore: bump' false true; commit a000004 'feat!: drop [skip ci]' true true)" > /dev/null
  assert_not_contains "$CHANGELOG" "publish"
  assert_contains "$CHANGELOG" "(bot) output"
  assert_contains "$CHANGELOG" "- bump"
  assert_contains "$CHANGELOG" "drop"
}

test_an_exclamation_mark_declares_a_breaking_change() {
  changelog::generate <<< "$(commit a000001 'feat(api)!: remove it [skip ci]' false true)" > /dev/null
  assert_contains "$CHANGELOG" "## Breaking Changes
- **api**: remove it"
  assert_contains "$CHANGELOG" "## Features"
}

test_commits_are_grouped_by_type() {
  changelog::generate <<< "$(commit aaaaaaa1 'feat(api): add an endpoint'; commit bbbbbbb2 'fix: handle null'; commit ccccccc3 'feat: more')" > /dev/null
  assert_equals "## Features
- **api**: add an endpoint [#12](https://github.com/o/r/pull/12) ([Dev]($COMMIT_URL/aaaaaaa1))
- more ([Dev]($COMMIT_URL/ccccccc3))

## Bug Fixes
- handle null ([Dev]($COMMIT_URL/bbbbbbb2))" "$CHANGELOG"
}

test_sections_follow_the_order_of_the_types() {
  changelog::generate <<< "$(commit a000001 'ci: x'; commit a000002 'refactor: y'; commit a000003 'feat: z')" > /dev/null
  local titles
  titles=$(grep '^## ' <<< "$CHANGELOG" | tr '\n' ',')
  assert_equals "## Features,## Code Refactoring,## Continuous Integration," "$titles"
}

test_commits_without_a_known_type_are_listed_apart() {
  changelog::generate <<< "$(commit aaaaaaa1 'Update README.md'; commit bbbbbbb2 'deps: bump x')" > /dev/null
  assert_contains "$CHANGELOG" "- aaaaaaa: Update README.md [#12](https://github.com/o/r/pull/12) ([Dev]($COMMIT_URL/aaaaaaa1))"
  assert_contains "$CHANGELOG" "- bump x ([Dev]($COMMIT_URL/bbbbbbb2))"
  assert_not_contains "$CHANGELOG" "## Features"
}

test_breaking_changes_come_first_and_stay_in_their_section() {
  changelog::generate <<< "$(commit aaaaaaa1 'feat: new api' true; commit bbbbbbb2 'fix: small')" > /dev/null
  local first
  first=$(head -1 <<< "$CHANGELOG")
  assert_equals "## Breaking Changes" "$first"
  assert_contains "$CHANGELOG" "## Features"
}

test_merge_commits_are_ignored() {
  changelog::generate <<< "$(commit aaaaaaa1 'Merge pull request #5 from o/branch'; commit bbbbbbb2 'fix: x')" > /dev/null
  assert_not_contains "$CHANGELOG" "Merge"
  assert_contains "$CHANGELOG" "## Bug Fixes"
}

run_tests
