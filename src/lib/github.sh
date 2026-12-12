#!/usr/bin/env bash
# Calls to the GitHub API, made with the GitHub CLI (`gh`, found on the runners).
# It authenticates with GH_TOKEN and addresses the repository of GITHUB_REPOSITORY.

# Separates the fields of the records printed by this file. It is not a
# whitespace, so that `read` keeps the empty fields, and it never appears in
# the text of a commit.
# shellcheck disable=SC2034  # used by the other files
readonly GITHUB_FIELD_SEPARATOR=$'\x1f'

# Names of all the tags of the repository, one per line.
github::list_tag_names() {
  gh api --paginate "repos/$GITHUB_REPOSITORY/tags" --jq '.[].name'
}

# Succeeds if the tag exists.
github::tag_exists() {
  local tag="$1"
  gh api "repos/$GITHUB_REPOSITORY/git/ref/tags/$tag" > /dev/null 2>&1
}

# Creates the tag on a commit, or moves it there if it already exists.
github::create_or_move_tag() {
  local tag="$1" sha="$2"
  if gh api --method POST "repos/$GITHUB_REPOSITORY/git/refs" \
      -f "ref=refs/tags/$tag" -f "sha=$sha" > /dev/null 2>&1; then
    return 0
  fi
  log::info "Could not create the tag \"$tag\", so the existing tag is moved to $sha"
  gh api --method PATCH "repos/$GITHUB_REPOSITORY/git/refs/tags/$tag" \
    -f "sha=$sha" -F force=true > /dev/null
}

# Deletes the release of a tag, if there is one (the tag itself stays).
github::delete_release_of_tag() {
  local tag="$1" release_id
  if ! release_id=$(gh api "repos/$GITHUB_REPOSITORY/releases/tags/$tag" --jq .id 2> /dev/null); then
    log::info "There is no release of the tag \"$tag\""
    return 0
  fi
  log::info "Deleting the release $release_id"
  gh api --method DELETE "repos/$GITHUB_REPOSITORY/releases/$release_id" > /dev/null
}

# Creates a release and prints the URL to upload its assets to.
#   $1 tag, $2 title, $3 draft (true|false), $4 prerelease (true|false), $5 body
github::create_release() {
  local tag="$1" title="$2" draft="$3" prerelease="$4" body="$5"
  gh api --method POST "repos/$GITHUB_REPOSITORY/releases" \
    -f "tag_name=$tag" -f "name=$title" -F "draft=$draft" -F "prerelease=$prerelease" \
    -f "body=$body" --jq .upload_url
}

# Uploads a file as an asset of a release, under the given name.
#   $1 upload URL, as printed by github::create_release; $2 file; $3 asset name
github::upload_asset() {
  local upload_url="$1" file="$2" name="$3"
  # the URL ends with a template, "{?name,label}"
  gh api --method POST "${upload_url%\{*}?name=$name" \
    -H 'Content-Type: application/octet-stream' --input "$file" > /dev/null
}

# Commits between two refs, one per line, as
#   sha <sep> url <sep> author <sep> header <sep> breaking <sep> bot
# where <sep> is $GITHUB_FIELD_SEPARATOR, header is the first line of the commit
# message, and breaking is "true" if another line starts with "BREAKING CHANGE:".
github::list_commits() {
  local base="$1" head="$2"
  gh api --paginate "repos/$GITHUB_REPOSITORY/compare/$base...$head" --jq '
    .commits[] | [
      .sha,
      .html_url,
      .commit.author.name,
      (.commit.message | split("\n")[0]),
      (.commit.message | split("\n")[1:] | map(test("^BREAKING[ -]CHANGES?:\\s+")) | any | tostring),
      (.author.type == "Bot" or ((.author.login // "") | test("(-bot|\\[bot\\])$")) | tostring)
    ] | join("\u001f")'
}

# Pull requests of a commit, one per line, as: number <sep> url
github::list_pull_requests() {
  local sha="$1"
  gh api "repos/$GITHUB_REPOSITORY/commits/$sha/pulls" \
    --jq '.[] | [(.number | tostring), .html_url] | join("\u001f")'
}

# Title of a pull request given its URL, or nothing if it cannot be read.
github::pull_request_title() {
  local url="$1"
  local pattern='^https?://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)'
  [[ $url =~ $pattern ]] || return 0
  gh api "repos/${BASH_REMATCH[1]}/${BASH_REMATCH[2]}/pulls/${BASH_REMATCH[3]}" --jq .title 2> /dev/null || true
}
