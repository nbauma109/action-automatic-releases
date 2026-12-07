#!/usr/bin/env bash
# Entry point of the action: creates a GitHub release with a changelog and assets.
#
# Inputs, from the environment (see action.yml):
#   INPUT_REPO_TOKEN, INPUT_AUTOMATIC_RELEASE_TAG, INPUT_DRAFT, INPUT_PRERELEASE,
#   INPUT_TITLE, INPUT_FILES, INPUT_FORMAT_RELEASE_NOTES, INPUT_POM_FILE
# Context, provided by GitHub Actions:
#   GITHUB_REPOSITORY, GITHUB_SHA, GITHUB_REF, GITHUB_OUTPUT, GITHUB_ENV
#
# Written for bash 3.2 and later, so that it also runs on macOS.

set -eo pipefail

SOURCE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
for library in log semver github changelog release_notes upload; do
  # shellcheck source=/dev/null
  source "$SOURCE_DIR/lib/$library.sh"
done

# Prints the name of a tag given its ref ("refs/tags/v1.0" gives "v1.0"),
# or nothing if the ref is not a tag.
release::tag_of_ref() {
  local ref="$1"
  [[ $ref =~ ^(refs/)?tags/(.+)$ ]] && echo "${BASH_REMATCH[2]}"
  return 0
}

# Fails with an explanation unless the value is "true" or "false".
release::require_boolean() {
  [[ $2 == true || $2 == false ]] || log::die "The input \"$1\" must be true or false, not \"$2\"."
}

# Prints the tag of the previous release, or nothing if there is none.
# For an automatic release, the tag is always the same, so it is the previous one too.
release::previous_tag() {
  local release_tag="$1" current
  if [[ -n $INPUT_AUTOMATIC_RELEASE_TAG ]]; then
    echo "$INPUT_AUTOMATIC_RELEASE_TAG"
    return 0
  fi
  current=$(semver::parse "$release_tag") ||
    log::die "The input \"automatic_release_tag\" was not set and the current tag \"$release_tag\" does not appear to conform to semantic versioning."
  github::list_tag_names | semver::latest_before "$current"
}

# Sets CHANGELOG to the changelog of the commits since the previous release.
release::generate_changelog() {
  local previous_tag="$1" base commits
  log::group "Retrieving commit history"
  if [[ -n $previous_tag ]] && github::tag_exists "$previous_tag"; then
    base="$previous_tag"
  else
    log::info "Could not find the tag \"$previous_tag\". Assuming this is the first release."
    base=HEAD
  fi
  log::info "Retrieving commits between $base and $GITHUB_SHA"
  if ! commits=$(github::list_commits "$base" "$GITHUB_SHA"); then
    log::warning "Could not find any commits between $base and $GITHUB_SHA"
    commits=""
  fi
  log::endgroup

  log::group "Generating changelog"
  changelog::generate <<< "$commits"
  if [[ ${INPUT_FORMAT_RELEASE_NOTES:-true} != false ]]; then
    # shellcheck disable=SC2034  # read by notes::format
    NOTES_POM_FILE="$INPUT_POM_FILE"
    # The formatter stops at its first error: it runs with "set -e" and outside
    # of any condition, where bash would ignore "set -e".
    local formatted status
    set +e
    formatted=$(set -e; notes::format <<< "$CHANGELOG")
    status=$?
    set -e
    if (( status == 0 )); then
      CHANGELOG="$formatted"
    else
      log::warning "Could not format the release notes, keeping the generated changelog."
    fi
  fi
  log::debug "Changelog: $CHANGELOG"
  log::endgroup
}

release::main() {
  [[ -n $INPUT_REPO_TOKEN ]] || log::die "The input \"repo_token\" is required."
  release::require_boolean draft "$INPUT_DRAFT"
  release::require_boolean prerelease "$INPUT_PRERELEASE"
  export GH_TOKEN="$INPUT_REPO_TOKEN"

  log::group "Determining release tags"
  local release_tag previous_tag
  release_tag="${INPUT_AUTOMATIC_RELEASE_TAG:-$(release::tag_of_ref "$GITHUB_REF")}"
  [[ -n $release_tag ]] ||
    log::die "The input \"automatic_release_tag\" was not set and this does not appear to be a GitHub tag event. (Event: $GITHUB_REF)"
  previous_tag=$(release::previous_tag "$release_tag")
  log::endgroup

  release::generate_changelog "$previous_tag"

  if [[ -n $INPUT_AUTOMATIC_RELEASE_TAG ]]; then
    log::group "Generating release tag"
    github::create_or_move_tag "$release_tag" "$GITHUB_SHA"
    github::delete_release_of_tag "$release_tag"
    log::endgroup
  fi

  log::group "Generating new GitHub release for the \"$release_tag\" tag"
  local upload_url
  upload_url=$(github::create_release "$release_tag" "${INPUT_TITLE:-$release_tag}" \
    "$INPUT_DRAFT" "$INPUT_PRERELEASE" "$CHANGELOG")
  log::endgroup

  upload::files "$upload_url" "$INPUT_FILES"

  echo "AUTOMATIC_RELEASES_TAG=$release_tag" >> "$GITHUB_ENV"
  {
    echo "automatic_releases_tag=$release_tag"
    echo "upload_url=$upload_url"
  } >> "$GITHUB_OUTPUT"
}

# Runs only when executed, not when sourced by the tests.
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  release::main
fi
