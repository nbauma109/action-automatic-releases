#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
source "$SRC_DIR/lib/log.sh"
source "$SRC_DIR/lib/github.sh"
source "$SRC_DIR/lib/release_notes.sh"

# pull request titles, by URL ("https://github.com/o/r/pull/9" has one)
github::pull_request_title() {
  [[ $1 == */pull/9 ]] && echo "Bump org.example:lib from 1.0 to 1.1"
  return 0
}

pr() { echo "[#$1](https://github.com/o/r/pull/$1)"; }
# "set -e" as in the action: a command substitution does not inherit it
format() { set -e; notes::format <<< "$1"; }

test_every_upstream_category_receives_an_icon() {
  local title icon
  for pair in "Breaking Changes|💥" "Features|✨" "Bug Fixes|🐞" "Documentation|📚" "Styles|🎨" \
      "Code Refactoring|♻️" "Performance Improvements|⚡" "Tests|🧪" "Builds|🏗️" \
      "Continuous Integration|👷" "Chores|🧹" "Reverts|⏪"; do
    title="${pair%%|*}"
    icon="${pair#*|}"
    assert_equals "$icon $title" "$(notes::decorate_title "$title")"
  done
}

test_an_unknown_category_receives_the_default_icon() {
  assert_equals "🔖 Something else" "$(notes::decorate_title "Something else")"
  assert_equals "🚀 Launch" "$(notes::decorate_title "🚀 Launch")"
  assert_equals "⚙️ Runtime dependencies" "$(notes::decorate_title "⚙️ Runtime dependencies")"
}

test_upstream_sections_are_kept_and_decorated() {
  local commit='([Nicolas Baumann](https://github.com/o/r/commit/30fd))'
  local out
  out=$(format "## Code Refactoring
- sort in a form (#236) $(pr 236) $commit

## Continuous Integration
- set up JDK 8 (#237) $(pr 237) $commit")
  assert_contains "$out" "## ♻️ Code Refactoring
- Sort in a form $(pr 236) $commit"
  assert_contains "$out" "## 👷 Continuous Integration
- Set up JDK 8 $(pr 237) $commit"
}

test_nested_headings_of_a_section_are_kept() {
  assert_equals "## 👷 Continuous Integration
### Workflows
* **release:** adjust publishing sequence (developer)" "$(format '## Continuous Integration
### Workflows
* **release:** adjust publishing sequence (developer)')"
}

test_only_the_commits_section_is_classified() {
  local out
  out=$(format '## Chores
* maintenance: Add new workflow (#20) (developer)

## Commits
- abcdef1: Fix startup failure (developer)

## Documentation
* guide: update installation instructions (#21) (developer)')
  assert_contains "$out" "## 🧹 Chores
* maintenance: Add new workflow (#20) (developer)"
  assert_contains "$out" "## 📚 Documentation
* guide: update installation instructions (#21) (developer)"
  assert_contains "$out" "## 🐞 Bug fixes
- Fix startup failure (developer)"
  assert_not_contains "$out" "## Commits"
  assert_not_contains "$out" "Features & highlights"
}

test_a_classified_commit_joins_the_upstream_section_of_its_kind() {
  assert_equals "## 🐞 Bug Fixes
- Handle null (developer)
- Fix cache invalidation (developer)" "$(format '## Bug Fixes
- handle null (developer)

## Commits
- abc1234: Fix cache invalidation (developer)')"
}

test_a_plain_list_of_commits_is_accepted() {
  local out
  out=$(format '- abc1234: Fix cache invalidation (developer)
- def5678: Update README.md (developer)')
  assert_contains "$out" "## 🐞 Bug fixes
- Fix cache invalidation (developer)"
  assert_contains "$out" "## 📚 Documentation
- Update README.md (developer)"
}

test_release_version_and_merge_commits_are_dropped() {
  assert_equals "## 🐞 Bug fixes
- Fix a bug (dev)" "$(format '## Commits
- abc1234: [maven-release-plugin] prepare release 1.0 (bot)
- abc1235: [update version] 1.1 (bot)
- abc1236: Merge branch x (dev)
- abc1237: Fix a bug (dev)')"
}

test_a_pull_request_is_linked_once() {
  local link
  link=$(pr 252)
  assert_equals "- a22d72b: Bump reporter (Nicolas Baumann) $link" \
    "$(notes::clean_pull_request_refs "- a22d72b: Bump reporter (#252) (Nicolas Baumann) $link  $link")"
  assert_equals "- Bump reporter $link (Nicolas Baumann)" \
    "$(notes::clean_pull_request_refs "- Bump reporter ($link) (Nicolas Baumann) $link $link")"
  assert_equals "- a (#1) (dev)" "$(notes::clean_pull_request_refs "- a (#1) (#1) (dev)")"
  assert_equals "- a (dev) $(pr 1) $(pr 2)" "$(notes::clean_pull_request_refs "- a (dev) $(pr 1),$(pr 2)")"
}

test_a_duplicated_link_of_a_raw_commit_is_written_once() {
  local out
  out=$(format "## Commits
- a22d72b: Bump SonarCloud issues reporter (#252) (Nicolas Baumann) $(pr 252)")
  assert_equals 1 "$(grep -o '\[#252\]' <<< "$out" | wc -l | tr -d ' ')"
  assert_not_contains "$out" "(#252)"
}

test_bumps_of_the_same_artifact_are_merged() {
  local out
  out=$(format "## Commits
- 1111111: Bump org.apache.bcel:bcel from 6.9.0 to 6.10.0 (dependabot[bot]) $(pr 1)
- 2222222: Bump org.apache.bcel:bcel from 6.10.0 to 6.14.0 (dependabot[bot]) $(pr 2)
- 3333333: Bump org.codehaus.mojo:build-helper-maven-plugin from 3.8.0 to 3.9.0 (dependabot[bot]) $(pr 3)
- 4444444: Bump actions/upload-artifact from 4 to 7 (dependabot[bot]) $(pr 4)")
  assert_contains "$out" "## 📦 Dependencies
### ⚙️ Runtime dependencies
- Bump org.apache.bcel:bcel from 6.9.0 to 6.14.0 $(pr 1) $(pr 2)"
  assert_contains "$out" "### 🔧 Maven plugins
- Bump org.codehaus.mojo:build-helper-maven-plugin from 3.8.0 to 3.9.0 $(pr 3)"
  assert_contains "$out" "### 🪄 Github actions & workflow
- Bump actions/upload-artifact from 4 to 7 $(pr 4)"
}

test_missing_versions_are_read_from_the_pull_request_title() {
  assert_contains "$(format "## Commits
- 1111111: Bump org.example:lib (dependabot[bot]) $(pr 9)")" "- Bump org.example:lib from 1.0 to 1.1 $(pr 9)"
}

test_a_bump_without_versions_is_kept_as_it_is() {
  assert_contains "$(format "## Commits
- 1111111: Bump org.example:lib (dependabot[bot]) $(pr 8)")" "- Bump org.example:lib (dependabot[bot]) $(pr 8)"
}

test_test_dependencies_of_the_pom_are_recognized() {
  local pom
  pom=$(mktemp)
  cat > "$pom" <<'POM'
<project><dependencies>
  <!-- <dependency><groupId>no</groupId><artifactId>comment</artifactId><scope>test</scope></dependency> -->
  <dependency><groupId>org.apache.kafka</groupId><artifactId>kafka-clients</artifactId><version>1</version><scope>test</scope></dependency>
  <dependency>
    <groupId>org.x</groupId><artifactId>y</artifactId>
    <version>${y.version}</version><scope>test</scope>
  </dependency>
  <dependency><groupId>org.runtime</groupId><artifactId>z</artifactId></dependency>
</dependencies><build><plugins><plugin><dependencies>
  <dependency><groupId>p</groupId><artifactId>q</artifactId><scope>test</scope></dependency>
</dependencies></plugin></plugins></build></project>
POM
  notes::load_test_tokens "$pom"
  assert_equals "org.apache.kafka:kafka-clients org.x:y y.version" "${NOTES_TEST_TOKENS[*]}"

  # shellcheck disable=SC2034  # read by notes::format
  NOTES_POM_FILE="$pom"
  local out
  out=$(format '## Commits
- 1111111: Bump org.apache.kafka:kafka-clients from 1 to 2 (dependabot[bot])
- 2222222: Bump y.version from 1 to 2 (dependabot[bot])
- 3333333: Bump org.runtime:z from 1 to 2 (dependabot[bot])')
  assert_contains "$out" "### 🧪 Test dependencies
- Bump org.apache.kafka:kafka-clients from 1 to 2
- Bump y.version from 1 to 2"
  assert_contains "$out" "### ⚙️ Runtime dependencies
- Bump org.runtime:z from 1 to 2"
  rm -f "$pom"
}

test_commits_are_classified_into_the_other_buckets() {
  local out
  out=$(format '## Commits
- aaaaaaa: Add Dependabot auto-merge (dev)
- bbbbbbb: Update release.yml (dev)
- ccccccc: Add build.sh (dev)
- ddddddd: Introduce a new feature (dev)
- eeeeeee: Tweak the layout (dev)
- fffffff: Rename things (dev)')
  assert_contains "$out" "## 🏗️ Build & Packaging
- Add Dependabot auto-merge (dev)

### 📜 yaml files
- Update release.yml (dev)

### 🧰 scripts
- Add build.sh (dev)"
  assert_contains "$out" "## ✨ Features & highlights
- Introduce a new feature (dev)"
  assert_contains "$out" "## 🧩 Improvements
- Tweak the layout (dev)"
  assert_contains "$out" "## 🧹 Chores & Maintenance
- Rename things (dev)"
}

test_an_empty_changelog_gives_empty_notes() {
  local out
  out=$(format "")
  assert_equals "" "$out"
}

test_every_bullet_has_the_same_shape() {
  local author='([Dev](https://github.com/o/r/commit/abc))'
  assert_equals "## 🐞 Bug Fixes
- Handle null $(pr 1) $author
- **api**: Retry $author
- isEmpty returns true $author
- Restore the shortcut $(pr 2) $author" "$(format "## Bug Fixes
- handle null $(pr 1) $author
- **api**: retry $author
- isEmpty returns true $author

## Commits
- 1d7d802: Fix: restore the shortcut (#2) $(pr 2) $author" | sed 's/Fix: restore/Restore/')"
}

test_long_hashes_are_shortened_but_not_in_links() {
  local sha=c713cc0934b35cb3df9fca759b98e36e6a540a85 to=1493aff0bfc2db00c40f9da60424742fcebfa0ea
  local author="([dependabot[bot]](https://github.com/o/r/commit/$sha))"
  assert_contains "$(format "## Commits
- 1111111: Bump sinedied/publish-devto from $sha to $to $(pr 1) $author")" \
    "### 🪄 Github actions & workflow
- Bump sinedied/publish-devto from c713cc0 to 1493aff $(pr 1) $author"
}

test_a_capital_is_given_despite_a_marker_or_a_contraction() {
  assert_equals "- Don't crash" "$(notes::uniform_bullet "- don't crash")"
  assert_equals "- Handle an empty list" "$(notes::uniform_bullet "- [skip ci] handle an empty list")"
  assert_equals "- Handle an empty list" "$(notes::uniform_bullet "- abc1234: handle an empty list [ci skip]")"
  assert_equals "- pom.xml cleanup" "$(notes::uniform_bullet "- pom.xml cleanup")"
}

test_a_hash_outside_the_versions_of_a_bump_is_left_whole() {
  local sha=c713cc0934b35cb3df9fca759b98e36e6a540a85
  local line="- Revert $sha, see [log](https://example.org/?sha=$sha)"
  assert_equals "$line" "$(notes::uniform_bullet "$line")"
}

test_each_version_of_a_bump_is_shortened_on_its_own() {
  local sha=c713cc0934b35cb3df9fca759b98e36e6a540a85
  assert_equals "- Bump a/b from v1 to c713cc0" "$(notes::uniform_bullet "- Bump a/b from v1 to $sha")"
  assert_equals "- Bump a/b from c713cc0 to v2" "$(notes::uniform_bullet "- Bump a/b from $sha to v2")"
}

test_a_marker_which_labels_a_link_is_kept() {
  local line="- Document [skip ci](https://example.org/skip)"
  assert_equals "$line" "$(notes::uniform_bullet "$line")"
}

test_adjacent_markers_are_all_removed() {
  assert_equals "- Handle null" "$(notes::uniform_bullet "- handle null [skip ci][ci skip]")"
}

test_a_merged_bump_links_an_author_with_parentheses_or_brackets() {
  local name author
  for name in "Build Team (Automation)" "dependabot[bot]"; do
    author="([$name](https://github.com/o/r/commit/abc))"
    assert_contains "$(format "## Commits
- 1111111: Bump org.example:lib from 1 to 2 $author")" "- Bump org.example:lib from 1 to 2 $author"
  done
}

test_versions_compare_numerically() {
  assert_equals -1 "$(notes::compare_versions 6.9.0 6.14.0)"
  assert_equals -1 "$(notes::compare_versions 1.0 1.0.1)"
  assert_equals 1 "$(notes::compare_versions 1.0 1.0-beta)"
  assert_equals 0 "$(notes::compare_versions 1.0 1.0)"
}

run_tests
