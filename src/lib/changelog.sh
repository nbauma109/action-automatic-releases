#!/usr/bin/env bash
# Builds the changelog of a release from its commits, which are read as
# conventional commits (https://www.conventionalcommits.org): "type(scope): subject".
#
# The changelog is a Markdown document with one section per commit type that
# is found, in the order of CHANGELOG_TYPES, preceded by the breaking changes
# and followed by "Commits", for those without a known type:
#
#   ## Breaking Changes
#   - **scope**: subject [#12](url) ([author](commit url))
#
#   ## Features
#   - **scope**: subject [#12](url) ([author](commit url))
#
#   ## Commits
#   - 1a2b3c4: header [#13](url) ([author](commit url))

# The commit types that get a section, and the title of the section (same order).
CHANGELOG_TYPES=(feat fix docs style refactor perf test build ci chore revert)
CHANGELOG_TITLES=(
  "Features" "Bug Fixes" "Documentation" "Styles" "Code Refactoring"
  "Performance Improvements" "Tests" "Builds" "Continuous Integration" "Chores" "Reverts"
)

# What the commits of the changelog are made of, one element per commit:
CHANGELOG_ENTRY_TYPES=()     # type of the commit, empty if it has none
CHANGELOG_ENTRY_LINES=()     # Markdown bullet of the commit
CHANGELOG_ENTRY_BREAKING=()  # "true" if the commit has a breaking change

# Prints the pull requests of a commit as Markdown links with a leading space:
# " [#12](url),[#13](url)", or nothing if there is none.
changelog::pull_request_links() {
  local sha="$1" links="" number url
  while IFS="$GITHUB_FIELD_SEPARATOR" read -r number url; do
    [[ -n $number ]] || continue
    [[ -n $links ]] && links+=","
    links+="[#$number]($url)"
  done < <(github::list_pull_requests "$sha")
  [[ -z $links ]] || echo " $links"
}

# Adds a commit to the entries of the changelog.
#   $1 sha, $2 commit URL, $3 author, $4 header (first line of the message),
#   $5 "true" if it has a breaking change, $6 pull request links (see above),
#   $7 "true" if it is from a bot
changelog::add_commit() {
  local sha="$1" url="$2" author="$3" header="$4" breaking="$5" links="$6" bot="${7:-false}"
  local skip_pattern='\[(skip ci|ci skip)\]'

  # "type(scope): subject" - the type and the scope are optional
  local header_pattern='^([[:alnum:]_]*)(\((.*)\))?!?: (.*)$'
  # "type!: subject" declares a breaking change, footer or not
  local bang_pattern='^[[:alnum:]_]*(\([^)]*\))?!: '
  local merge_pattern='^Merge pull request #(.*) from (.*)$'
  local type="" scope="" subject="" line

  if [[ $header =~ $merge_pattern ]]; then
    log::debug "Ignoring the merge commit: $header"
    return 0
  fi

  [[ ! $header =~ $bang_pattern ]] || breaking=true

  # what a bot commits without starting the CI, such as a published file, is of
  # no interest to a user
  if [[ $bot == true && $breaking != true && $header =~ $skip_pattern ]]; then
    log::debug "Ignoring the commit of a bot: $header"
    return 0
  fi

  if [[ $header =~ $header_pattern ]]; then
    type="${BASH_REMATCH[1]}"
    scope="${BASH_REMATCH[3]}"
    subject="${BASH_REMATCH[4]}"
  fi

  if [[ -n $type ]]; then
    line="- "
    [[ -z $scope ]] || line+="**$scope**: "
    line+="$subject$links ([$author]($url))"
  else
    line="- ${sha:0:7}: $header$links ([$author]($url))"
  fi

  CHANGELOG_ENTRY_TYPES+=("$type")
  CHANGELOG_ENTRY_LINES+=("$line")
  CHANGELOG_ENTRY_BREAKING+=("$breaking")
  log::info "Adding the commit \"$header\" to the changelog"
}

# Prints a section of the changelog: its title, then the bullets of the entries
# that a selector accepts. The selector is the command that follows the title,
# called with its own arguments, then the type and the breaking flag of an entry.
# Prints nothing if no entry is selected.
changelog::section() {
  local title="$1"
  shift
  local bullets="" i
  for ((i = 0; i < ${#CHANGELOG_ENTRY_LINES[@]}; i++)); do
    if "$@" "${CHANGELOG_ENTRY_TYPES[$i]}" "${CHANGELOG_ENTRY_BREAKING[$i]}"; then
      bullets+=$'\n'"${CHANGELOG_ENTRY_LINES[$i]}"
    fi
  done
  [[ -z $bullets ]] || printf '## %s%s' "$title" "$bullets"
}

# Selectors for changelog::section. Each one receives the type and the breaking
# flag of an entry, after the arguments it was given (if any).
changelog::is_breaking() { [[ $2 == true ]]; }
changelog::is_of_type() { [[ $2 == "$1" ]]; }   # $1: the type to select
changelog::has_no_known_type() {
  local type="$1" known
  [[ -n $type ]] || return 0
  for known in "${CHANGELOG_TYPES[@]}"; do
    [[ $type != "$known" ]] || return 1
  done
}

# Prints the changelog of the entries added with changelog::add_commit:
# the sections, separated by a blank line.
changelog::render() {
  local changelog="" section i
  section=$(changelog::section "Breaking Changes" changelog::is_breaking)
  [[ -z $section ]] || changelog+="$section"
  for ((i = 0; i < ${#CHANGELOG_TYPES[@]}; i++)); do
    section=$(changelog::section "${CHANGELOG_TITLES[$i]}" changelog::is_of_type "${CHANGELOG_TYPES[$i]}")
    [[ -z $section ]] || changelog+="${changelog:+$'\n\n'}$section"
  done
  section=$(changelog::section "Commits" changelog::has_no_known_type)
  [[ -z $section ]] || changelog+="${changelog:+$'\n\n'}$section"
  printf '%s\n' "$changelog"
}

# Reads the commits (see github::list_commits) and sets CHANGELOG to their
# changelog. It sets a variable instead of printing, so that the log lines it
# prints along the way are not mistaken for the changelog.
changelog::generate() {
  CHANGELOG_ENTRY_TYPES=()
  CHANGELOG_ENTRY_LINES=()
  CHANGELOG_ENTRY_BREAKING=()
  local sha url author header breaking bot
  while IFS="$GITHUB_FIELD_SEPARATOR" read -r sha url author header breaking bot; do
    [[ -n $sha ]] || continue
    log::debug "Searching the pull requests of the commit $sha"
    changelog::add_commit "$sha" "$url" "$author" "$header" "$breaking" "$(changelog::pull_request_links "$sha")" "$bot"
  done
  # shellcheck disable=SC2034  # read by the caller
  CHANGELOG=$(changelog::render)
}
