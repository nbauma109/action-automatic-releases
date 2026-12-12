#!/usr/bin/env bash
# Formats the changelog (see changelog.sh): deterministic, no LLM.
#
# - The sections that come from conventional commit types ("Features", "Code
#   Refactoring", ...) are kept, each with an icon.
# - The bullets of the "## Commits" section, which have no known type, are
#   classified by their text into Features, Bug fixes, Improvements, Dependencies,
#   Chores, Build & Packaging or Documentation. They join the section of the same
#   kind if the changelog already has one.
# - Maven release, "[update version]" and merge commits are left out, as are the
#   "[skip ci]" commits of bots.
# - Every bullet has the same shape, "Subject [#12](url) ([author](commit url))":
#   no hash, a capital, and the long hashes of versions shortened.
# - The bumps of one dependency are merged: "Bump <artifact> from <min> to <max>".
#   A bump that does not tell its versions gets them from its pull request title.
# - Every bullet links each pull request once.
#
# Written for bash 3.2 (macOS), so there are no associative arrays: the records
# are parallel arrays, and the few lookups are linear searches.

# ---------------------------------------------------------------------------
# Section titles and icons
# ---------------------------------------------------------------------------

readonly NOTES_DEFAULT_ICON='🔖'

# Prints the icon of a section, from its title in lowercase and without icon.
notes::icon_of() {
  case "$1" in
    "breaking changes") echo '💥' ;;
    "features" | "features & highlights") echo '✨' ;;
    "bug fixes" | "bug fixes & regressions") echo '🐞' ;;
    "improvements") echo '🧩' ;;
    "documentation") echo '📚' ;;
    "styles") echo '🎨' ;;
    "code refactoring") echo '♻️' ;;
    "performance improvements") echo '⚡' ;;
    "tests") echo '🧪' ;;
    "builds" | "build & packaging") echo '🏗️' ;;
    "continuous integration") echo '👷' ;;
    "chores" | "chores & maintenance") echo '🧹' ;;
    "reverts") echo '⏪' ;;
    "dependencies") echo '📦' ;;
    *) echo "$NOTES_DEFAULT_ICON" ;;
  esac
}

# Prints a title in lowercase, without the icon or any other symbol before the first letter.
notes::normalize_title() {
  printf '%s' "$1" | sed -E 's/^[^[:alnum:]]+//' | tr '[:upper:]' '[:lower:]'
}

# Prints a section title with its icon, unless it already starts with a symbol.
notes::decorate_title() {
  local title="$1"
  # a first character outside printable ASCII is taken for an icon
  if printf '%s' "$title" | LC_ALL=C grep -q '^[^ -~]'; then
    printf '%s' "$title"
  else
    printf '%s %s' "$(notes::icon_of "$(notes::normalize_title "$title")")" "$title"
  fi
}

# ---------------------------------------------------------------------------
# Pull request references
# ---------------------------------------------------------------------------

# Prints a bullet with a single reference per pull request: the Markdown link
# "[#12](url)". A bare "(#12)" is dropped when the bullet links that pull
# request, a repeated link is dropped, and a link in parentheses is unwrapped.
notes::clean_pull_request_refs() {
  local line="$1"
  line=$(printf '%s' "$line" | sed -E \
    -e 's/\((\[#[0-9]+\]\([^) ]+\))\)/\1/g' \
    -e 's/[[:space:]]*,[[:space:]]*(\[#[0-9]+\]\()/ \1/g')

  local out="" rest match pre number url
  local seen=" " linked=" "
  local link_re='[[:space:]]*\[#([0-9]+)\]\(([^) ]+)\)'
  local bare_re='[[:space:]]*\(#([0-9]+)\)'

  rest="$line"
  while [[ $rest =~ $link_re ]]; do
    match="${BASH_REMATCH[0]}"
    number="${BASH_REMATCH[1]}"
    url="${BASH_REMATCH[2]}"
    pre="${rest%%"$match"*}"
    rest="${rest#*"$match"}"
    if [[ $seen == *" $number $url "* ]]; then
      out+="$pre"
    else
      seen+="$number $url "
      linked+="$number "
      out+="$pre$match"
    fi
  done
  line="$out$rest"

  out=""
  seen=" "
  rest="$line"
  while [[ $rest =~ $bare_re ]]; do
    match="${BASH_REMATCH[0]}"
    number="${BASH_REMATCH[1]}"
    pre="${rest%%"$match"*}"
    rest="${rest#*"$match"}"
    if [[ $linked == *" $number "* || $seen == *" $number "* ]]; then
      out+="$pre"
    else
      seen+="$number "
      out+="$pre$match"
    fi
  done
  printf '%s' "$out$rest"
}

# Sets NOTES_REFS to the pull request references of a text, separated by spaces,
# one per pull request, the links first (a link replaces the bare "(#12)" of
# the same pull request), and NOTES_URLS to the URLs of the links.
notes::extract_refs() {
  local rest="$1" number
  local numbers=" "
  local link_re='\[#([0-9]+)\]\(([^) ]+)\)'
  local bare_re='\(#([0-9]+)\)'
  NOTES_REFS=""
  NOTES_URLS=""

  while [[ $rest =~ $link_re ]]; do
    number="${BASH_REMATCH[1]}"
    rest="${rest#*"${BASH_REMATCH[0]}"}"
    if [[ $numbers != *" $number "* ]]; then
      numbers+="$number "
      NOTES_REFS+="${NOTES_REFS:+ }[#$number](${BASH_REMATCH[2]})"
    fi
    [[ ${BASH_REMATCH[2]} == http* ]] && NOTES_URLS+="${NOTES_URLS:+ }${BASH_REMATCH[2]}"
  done

  rest="$1"
  while [[ $rest =~ $bare_re ]]; do
    number="${BASH_REMATCH[1]}"
    rest="${rest#*"${BASH_REMATCH[0]}"}"
    if [[ $numbers != *" $number "* ]]; then
      numbers+="$number "
      NOTES_REFS+="${NOTES_REFS:+ }(#$number)"
    fi
  done
}

# ---------------------------------------------------------------------------
# Reading the changelog
# ---------------------------------------------------------------------------

# The sections that are kept as they are:
NOTES_SECTION_TITLES=()      # title, as written
NOTES_SECTION_BODIES=()      # the lines under the title
NOTES_SECTION_EXTRAS=()      # bullets of classified commits, appended to the section

# The commits to classify:
NOTES_COMMIT_IDS=()          # hash
NOTES_COMMIT_MESSAGES=()     # text after "<hash>: "
NOTES_COMMIT_TEXTS=()        # lowercase text, without links: what the classification reads
NOTES_COMMIT_BUCKETS=()      # see notes::classify
NOTES_COMMIT_REFS=()         # pull request references (see notes::extract_refs)
NOTES_COMMIT_URLS=()         # URLs of the pull requests

# Succeeds if a line is a Markdown bullet.
notes::is_bullet() {
  [[ $1 =~ ^[[:space:]]*[-*] ]]
}

# Succeeds if a bullet is of a commit that a bot made without starting the CI,
# such as the update of a published file: it is of no interest to a user.
notes::is_automation() {
  local skip_re='\[(skip ci|ci skip)\]'
  local bot_re='\([^()]*bot(\[bot\])?(\]\([^) ]+\))?\)'
  [[ $1 =~ $skip_re && $1 =~ $bot_re ]]
}

# Reads a changelog: keeps its sections and lists the bullets of "## Commits".
notes::read_changelog() {
  local input="$1" line title current=-1 in_commits=false has_sections=false
  local heading_re='^[[:space:]]*##[[:space:]]+(.+)$'
  local plain_bullets=()

  while IFS= read -r line || [[ -n $line ]]; do
    notes::is_automation "$line" && continue
    notes::is_bullet "$line" && plain_bullets+=("$line")
    if [[ $line =~ $heading_re ]]; then
      has_sections=true
      title="${BASH_REMATCH[1]}"
      title="${title%"${title##*[![:space:]]}"}"
      if [[ $(notes::normalize_title "$title") == commits ]]; then
        in_commits=true
        current=-1
      else
        in_commits=false
        NOTES_SECTION_TITLES+=("$title")
        NOTES_SECTION_BODIES+=("")
        NOTES_SECTION_EXTRAS+=("")
        current=$((${#NOTES_SECTION_TITLES[@]} - 1))
      fi
    elif [[ $in_commits == true ]]; then
      notes::is_bullet "$line" && notes::add_commit "$line"
    elif (( current >= 0 )); then
      NOTES_SECTION_BODIES[$current]+="${NOTES_SECTION_BODIES[$current]:+$'\n'}$line"
    fi
  done <<< "$input"

  # a plain list of commits, without any section, is accepted too
  if [[ $has_sections == false ]]; then
    for line in "${plain_bullets[@]}"; do notes::add_commit "$line"; done
  fi

  notes::drop_sections_without_bullets
}

# Keeps the sections that have a bullet, without the blank lines at their end.
notes::drop_sections_without_bullets() {
  local titles=() bodies=() extras=() i body line has_bullet
  for ((i = 0; i < ${#NOTES_SECTION_TITLES[@]}; i++)); do
    body="${NOTES_SECTION_BODIES[$i]}"
    while [[ $body == *$'\n' || $body == *' ' ]]; do body="${body%?}"; done
    has_bullet=false
    while IFS= read -r line; do
      notes::is_bullet "$line" && has_bullet=true
    done <<< "$body"
    [[ $has_bullet == true ]] || continue
    titles+=("${NOTES_SECTION_TITLES[$i]}")
    bodies+=("$body")
    extras+=("")
  done
  NOTES_SECTION_TITLES=("${titles[@]}")
  NOTES_SECTION_BODIES=("${bodies[@]}")
  NOTES_SECTION_EXTRAS=("${extras[@]}")
}

# Adds a bullet "- <hash>: <message>" to the commits to classify, unless it is
# of the Maven release plugin, an "[update version]" or a merge.
notes::add_commit() {
  local line="$1" commit_re='^[[:space:]]*[-*][[:space:]]*([0-9a-fA-F]{7,40}):[[:space:]]*(.+)$'
  [[ $line =~ $commit_re ]] || return 0
  local id="${BASH_REMATCH[1]}" message="${BASH_REMATCH[2]}"
  local lower merge_re=':[[:space:]]*merge([[:space:]]|$)'
  lower=$(printf '%s: %s' "$id" "$message" | tr '[:upper:]' '[:lower:]')
  [[ $lower == *"[maven-release-plugin]"* ]] && return 0
  [[ $lower == *"[update version]"* ]] && return 0
  [[ $lower =~ $merge_re ]] && return 0

  # the links hide the names of the repositories and the authors from the classification
  local text
  text=$(printf '%s' "$message" | sed -E -e 's/\[#[0-9]+\]\([^)]*\)//g' \
      -e 's/\(\[(.*)\]\([^) ]*\/commit\/[^) ]*\)\)$/(\1)/' | tr '[:upper:]' '[:lower:]')
  notes::extract_refs "$message"

  NOTES_COMMIT_IDS+=("$id")
  NOTES_COMMIT_MESSAGES+=("$message")
  NOTES_COMMIT_TEXTS+=("$text")
  NOTES_COMMIT_BUCKETS+=("")
  NOTES_COMMIT_REFS+=("$NOTES_REFS")
  NOTES_COMMIT_URLS+=("$NOTES_URLS")
}

# ---------------------------------------------------------------------------
# Test dependencies of a pom.xml
# ---------------------------------------------------------------------------

# Lowercase tokens that mark a test dependency in a pom.xml: "groupId:artifactId",
# and the name of the property that holds the version, if any.
NOTES_TEST_TOKENS=()

# Prints a text without the parts that start with an opening marker and end with a closing one.
notes::strip_between() {
  local text="$1" open="$2" close="$3" out="" rest
  while [[ $text == *"$open"* ]]; do
    out+="${text%%"$open"*}"
    rest="${text#*"$open"}"
    [[ $rest == *"$close"* ]] || { text=""; break; }
    text="${rest#*"$close"}"
  done
  printf '%s%s' "$out" "$text"
}

# Prints the text of the first <tag> of an XML fragment, trimmed.
notes::xml_text() {
  local fragment="$1" tag="$2" text
  [[ $fragment == *"<$tag>"* ]] || return 0
  text="${fragment#*"<$tag>"}"
  text="${text%%"</$tag>"*}"
  text="${text#"${text%%[![:space:]]*}"}"
  printf '%s' "${text%"${text##*[![:space:]]}"}"
}

# Reads the test dependencies of a pom.xml into NOTES_TEST_TOKENS.
notes::load_test_tokens() {
  local pom="$1" xml tag block scope group artifact version
  local property_re='^\$\{[[:space:]]*([^}]+[^}[:space:]])[[:space:]]*\}$'
  NOTES_TEST_TOKENS=()
  [[ -f $pom ]] || return 0

  xml=$(<"$pom")
  xml=$(notes::strip_between "$xml" '<!--' '-->')
  # only the dependencies of the project, not those of the build, the profiles or the management
  for tag in dependencyManagement pluginManagement build profiles reporting; do
    xml=$(notes::strip_between "$xml" "<$tag>" "</$tag>")
  done

  while [[ $xml == *"<dependency>"* ]]; do
    block="${xml#*"<dependency>"}"
    xml="${block#*"</dependency>"}"
    block="${block%%"</dependency>"*}"
    scope=$(notes::xml_text "$block" scope | tr '[:upper:]' '[:lower:]')
    [[ $scope == test ]] || continue
    group=$(notes::xml_text "$block" groupId)
    artifact=$(notes::xml_text "$block" artifactId)
    version=$(notes::xml_text "$block" version)
    if [[ -n $group && -n $artifact ]]; then
      NOTES_TEST_TOKENS+=("$(printf '%s:%s' "$group" "$artifact" | tr '[:upper:]' '[:lower:]')")
    fi
    if [[ $version =~ $property_re ]]; then
      NOTES_TEST_TOKENS+=("$(printf '%s' "${BASH_REMATCH[1]}" | tr '[:upper:]' '[:lower:]')")
    fi
  done
}

# ---------------------------------------------------------------------------
# Classification
# ---------------------------------------------------------------------------

# Succeeds if a text contains a bump of one of the test dependencies of the pom.xml.
notes::bumps_test_dependency() {
  local text="$1" token verb
  for token in "${NOTES_TEST_TOKENS[@]}"; do
    for verb in bump upgrade update; do
      [[ $text == *"$verb $token from"* ]] && return 0
    done
  done
  return 1
}

# Prints the bucket of a commit, from its lowercase text. Each commit goes in
# one bucket, the first that matches:
#   CHORES (configuration files, permissions), BUILD_YAML, BUILD_SCRIPTS,
#   DEP_TEST / DEP_MVN / DEP_GHA / DEP_RT (bumps), DOCS, IMPROVEMENTS (tests),
#   BUILD_CORE (CI), FIXES, IMPROVEMENTS, FEATURES, BUILD_CORE, CHORES.
notes::classify() {
  local text="$1"
  local word='[^[:alnum:]_]'

  [[ $text =~ (\.gitignore|\.gitattributes|\.editorconfig) ]] && { echo CHORES; return; }
  [[ $text =~ (chmod|permission) ]] && { echo CHORES; return; }

  [[ $text =~ \.ya?ml($word|$) ]] && { echo BUILD_YAML; return; }
  [[ $text =~ (\.(sh|bat|cmd)([^a-z0-9]|$)|(^|[^a-z])makefile($word|$)) ]] && { echo BUILD_SCRIPTS; return; }

  # a bump or an upgrade, and the bots of the dependencies
  if [[ $text =~ (^|$word)(bump|upgrade)($word|$) || $text == *"dependabot[bot]"* ]]; then
    notes::bumps_test_dependency "$text" && { echo DEP_TEST; return; }
    [[ $text =~ (junit|jupiter|testng|mockito|assertj|hamcrest) ]] && { echo DEP_TEST; return; }
    [[ $text =~ (-maven-plugin|maven-[[:alnum:]_]+-plugin) ]] && { echo DEP_MVN; return; }
    [[ $text =~ (actions/|workflow|-action|create-pull-request) ]] && { echo DEP_GHA; return; }
    # "owner/repository" is how an action is named
    [[ $text =~ (bump|upgrade)[[:space:]]+[a-z0-9_.-]+/[a-z0-9_./-]+ ]] && { echo DEP_GHA; return; }
    echo DEP_RT
    return
  fi

  # the topics come before the verbs, so that "add a doc" is not a feature
  [[ $text =~ (readme|doc|changelog|javadoc|comment|license|notice|contributing|code[_-]?of[_-]?conduct) ]] && { echo DOCS; return; }
  [[ $text =~ (test|surefire|failsafe) ]] && { echo IMPROVEMENTS; return; }
  [[ $text =~ (ci|pipeline|workflow|github[-[:space:]]?actions|actions/|codeql|codecov|dependabot|renovate|jitpack|jitci) ]] && { echo BUILD_CORE; return; }

  [[ $text =~ (fix|bug|issue|regress|correct|hotfix) ]] && { echo FIXES; return; }
  [[ $text =~ (improv|enhanc|optim|tweak|adjust|fine[-[:space:]]?tun) ]] && { echo IMPROVEMENTS; return; }
  [[ $text =~ (add|introduc|implement|support|enabl|feature|new) ]] && { echo FEATURES; return; }
  [[ $text =~ (^|[^a-z])(buil|packag|pom\.xml|maven|assembl|launch4j|distr|archiv|tar\.xz|releas|jit)([^a-z]|$) ]] && { echo BUILD_CORE; return; }

  echo CHORES
}

# ---------------------------------------------------------------------------
# Dependency bumps
# ---------------------------------------------------------------------------

# Prints -1, 0 or 1 as the version a is before, equal to or after b. The
# versions are split in segments at each symbol; the numeric segments are
# compared as numbers and come before the words.
notes::compare_versions() {
  local a=() b=() i x y
  read -r -a a <<< "$(printf '%s' "$1" | tr -c '[:alnum:]' ' ')"
  read -r -a b <<< "$(printf '%s' "$2" | tr -c '[:alnum:]' ' ')"
  local count=${#a[@]}
  (( ${#b[@]} > count )) && count=${#b[@]}

  for ((i = 0; i < count; i++)); do
    x="${a[$i]}"
    y="${b[$i]}"
    [[ $x == "$y" ]] && continue
    # a missing segment comes before a number ("1.0" < "1.0.1") and after a word ("1.0" > "1.0-beta")
    if [[ -z $x ]]; then [[ $y =~ ^[0-9]+$ ]] && echo -1 || echo 1; return; fi
    if [[ -z $y ]]; then [[ $x =~ ^[0-9]+$ ]] && echo 1 || echo -1; return; fi
    if [[ $x =~ ^[0-9]+$ && $y =~ ^[0-9]+$ ]]; then
      x="${x#"${x%%[!0]*}"}"
      y="${y#"${y%%[!0]*}"}"
      # more digits is a greater number
      (( ${#x} < ${#y} )) && { echo -1; return; }
      (( ${#x} > ${#y} )) && { echo 1; return; }
    elif [[ $x =~ ^[0-9]+$ ]]; then
      echo -1; return
    elif [[ $y =~ ^[0-9]+$ ]]; then
      echo 1; return
    else
      x=$(printf '%s' "$x" | tr '[:upper:]' '[:lower:]')
      y=$(printf '%s' "$y" | tr '[:upper:]' '[:lower:]')
    fi
    [[ $x == "$y" ]] && continue
    [[ $x < $y ]] && echo -1 || echo 1
    return
  done
  echo 0
}

# Prints the lowest or the highest of two versions, one of which may be empty.
#   $1 "min" or "max"
notes::pick_version() {
  local which="$1" first="$2" second="$3" order
  [[ -n $first ]] || { echo "$second"; return; }
  [[ -n $second ]] || { echo "$first"; return; }
  order=$(notes::compare_versions "$first" "$second")
  if [[ $which == min ]]; then
    [[ $order != 1 ]] && echo "$first" || echo "$second"
  else
    [[ $order != -1 ]] && echo "$first" || echo "$second"
  fi
}

# Titles of the pull requests read so far, so that each is requested once.
NOTES_TITLE_URLS=()
NOTES_TITLES=()

# Sets NOTES_TITLE to the title of a pull request; empty if it cannot be read.
notes::load_pull_request_title() {
  local url="$1" i
  for ((i = 0; i < ${#NOTES_TITLE_URLS[@]}; i++)); do
    if [[ ${NOTES_TITLE_URLS[$i]} == "$url" ]]; then
      NOTES_TITLE="${NOTES_TITLES[$i]}"
      return 0
    fi
  done
  NOTES_TITLE=$(github::pull_request_title "$url")
  NOTES_TITLE_URLS+=("$url")
  NOTES_TITLES+=("$NOTES_TITLE")
}

# Succeeds if a text matches a regular expression, whatever the case.
# BASH_REMATCH is left as `[[ =~ ]]` sets it.
notes::matches_ignoring_case() {
  local status
  shopt -s nocasematch
  [[ $1 =~ $2 ]]
  status=$?
  shopt -u nocasematch
  return $status
}

# Reads a pull request title: "Bump <artifact> from <a> to <b>", or just
# "... from <a> to <b>". Sets TITLE_ARTIFACT, TITLE_FROM and TITLE_TO (empty
# if not told), and fails if the title tells nothing.
notes::parse_title() {
  local title="$1"
  local bump_re='^[[:space:]]*bump[[:space:]]+(.+)[[:space:]]+from[[:space:]]+([0-9A-Za-z_.-]+)[[:space:]]+to[[:space:]]+([0-9A-Za-z_.-]+)[[:space:]]*$'
  local from_re='from[[:space:]]+([0-9A-Za-z_.-]+)[[:space:]]+to[[:space:]]+([0-9A-Za-z_.-]+)'
  local status=1
  TITLE_ARTIFACT="" TITLE_FROM="" TITLE_TO=""
  if notes::matches_ignoring_case "$title" "$bump_re"; then
    TITLE_ARTIFACT="${BASH_REMATCH[1]}" TITLE_FROM="${BASH_REMATCH[2]}" TITLE_TO="${BASH_REMATCH[3]}"
    status=0
  elif notes::matches_ignoring_case "$title" "$from_re"; then
    TITLE_FROM="${BASH_REMATCH[1]}" TITLE_TO="${BASH_REMATCH[2]}"
    status=0
  fi
  return $status
}

# Reads the title of the first pull request, among the URLs, that tells
# something (see notes::parse_title). Fails if there is none.
notes::resolve_from_pull_requests() {
  local url
  for url in $1; do
    notes::load_pull_request_title "$url"
    notes::parse_title "$NOTES_TITLE" && return 0
  done
  return 1
}

# The bumps of one bucket, merged by artifact:
NOTES_DEP_KEYS=()        # lowercase artifact, or the whole line if there is no artifact
NOTES_DEP_ARTIFACTS=()   # artifact as written, empty if unknown
NOTES_DEP_FIRST_IDS=()   # hash of the first commit
NOTES_DEP_FIRST_LINES=() # "<hash>: <message>" of the first commit
NOTES_DEP_FROM=()        # lowest version
NOTES_DEP_TO=()          # highest version
NOTES_DEP_REFS=()        # pull request references
NOTES_DEP_URLS=()        # pull request URLs
NOTES_DEP_AUTHORS=()     # link to the author of the first commit, if any

# Reads the bumps of the commits of a bucket into the NOTES_DEP_* arrays.
notes::collect_bumps() {
  local bucket="$1" i
  local with_versions_re='(bump|upgrade|update)[[:space:]]+([A-Za-z0-9_.:-]+(/[A-Za-z0-9_.:-]+)?)[[:space:]]+from[[:space:]]+([0-9A-Za-z_.-]+)[[:space:]]+to[[:space:]]+([0-9A-Za-z_.-]+)'
  local without_versions_re='(bump|upgrade)[[:space:]]+([A-Za-z0-9_.:-]+(/[A-Za-z0-9_.:-]+)?)'
  NOTES_DEP_KEYS=() NOTES_DEP_ARTIFACTS=() NOTES_DEP_FIRST_IDS=() NOTES_DEP_FIRST_LINES=()
  NOTES_DEP_FROM=() NOTES_DEP_TO=() NOTES_DEP_REFS=() NOTES_DEP_URLS=() NOTES_DEP_AUTHORS=()
  local author_re='\(\[[^()]*\]\([^) ]+/commit/[^) ]+\)\)$'

  for ((i = 0; i < ${#NOTES_COMMIT_IDS[@]}; i++)); do
    [[ ${NOTES_COMMIT_BUCKETS[$i]} == "$bucket" ]] || continue
    local id="${NOTES_COMMIT_IDS[$i]}" message="${NOTES_COMMIT_MESSAGES[$i]}"
    local artifact="" from="" to="" key index

    # the commit tells the artifact and the versions...
    if notes::matches_ignoring_case "$message" "$with_versions_re"; then
      artifact="${BASH_REMATCH[2]}" from="${BASH_REMATCH[4]}" to="${BASH_REMATCH[5]}"
    elif notes::matches_ignoring_case "$message" "$without_versions_re"; then
      artifact="${BASH_REMATCH[2]}"
    fi
    # ...or else its pull request does
    if [[ -z $artifact || -z $from || -z $to ]] && notes::resolve_from_pull_requests "${NOTES_COMMIT_URLS[$i]}"; then
      [[ -n $artifact ]] || artifact="$TITLE_ARTIFACT"
      [[ -n $from ]] || from="$TITLE_FROM"
      [[ -n $to ]] || to="$TITLE_TO"
    fi

    # without an artifact, there is nothing to merge: the commit is kept as it is
    if [[ -n $artifact ]]; then
      key=$(printf '%s' "$artifact" | tr '[:upper:]' '[:lower:]')
    else
      key="__RAW__::$id: $message"
    fi
    index=$(notes::bump_index "$key")
    if [[ -z $index ]]; then
      index=${#NOTES_DEP_KEYS[@]}
      NOTES_DEP_KEYS+=("$key") NOTES_DEP_ARTIFACTS+=("$artifact")
      NOTES_DEP_FIRST_IDS+=("$id") NOTES_DEP_FIRST_LINES+=("$id: $message")
      NOTES_DEP_FROM+=("$from") NOTES_DEP_TO+=("$to")
      NOTES_DEP_REFS+=("") NOTES_DEP_URLS+=("") NOTES_DEP_AUTHORS+=("")
      [[ $message =~ $author_re ]] && NOTES_DEP_AUTHORS[$index]="${BASH_REMATCH[0]}"
    elif [[ -n $artifact ]]; then
      NOTES_DEP_FROM[$index]=$(notes::pick_version min "${NOTES_DEP_FROM[$index]}" "$from")
      NOTES_DEP_TO[$index]=$(notes::pick_version max "${NOTES_DEP_TO[$index]}" "$to")
    fi
    NOTES_DEP_REFS[$index]=$(notes::merge_words "${NOTES_DEP_REFS[$index]}" "${NOTES_COMMIT_REFS[$i]}")
    NOTES_DEP_URLS[$index]=$(notes::merge_words "${NOTES_DEP_URLS[$index]}" "${NOTES_COMMIT_URLS[$i]}")
  done
}

# Prints the index of a key in NOTES_DEP_KEYS; nothing if it is not there.
notes::bump_index() {
  local i
  for ((i = 0; i < ${#NOTES_DEP_KEYS[@]}; i++)); do
    [[ ${NOTES_DEP_KEYS[$i]} == "$1" ]] && { echo "$i"; return; }
  done
  return 0
}

# Prints the words (separated by spaces) of two lists, each word once, in order.
notes::merge_words() {
  local merged="$1" word
  for word in $2; do
    [[ " $merged " == *" $word "* ]] || merged+="${merged:+ }$word"
  done
  printf '%s' "$merged"
}

# Appends to NOTES_TEXT the bullets of the merged bumps of a bucket, by artifact.
notes::render_bumps() {
  local i key from to line sorted
  sorted=$(printf '%s\n' "${NOTES_DEP_KEYS[@]}" | LC_ALL=C sort)
  while IFS= read -r key; do
    [[ -n $key ]] || continue
    i=$(notes::bump_index "$key")
    from="${NOTES_DEP_FROM[$i]}"
    to="${NOTES_DEP_TO[$i]}"
    # last chance for the versions: the pull requests of all the merged commits
    if [[ -n ${NOTES_DEP_ARTIFACTS[$i]} && ( -z $from || -z $to ) ]] \
        && notes::resolve_from_pull_requests "${NOTES_DEP_URLS[$i]}"; then
      [[ -n $from ]] || from="$TITLE_FROM"
      [[ -n $to ]] || to="$TITLE_TO"
    fi

    if [[ -n ${NOTES_DEP_ARTIFACTS[$i]} && -n $from && -n $to ]]; then
      line="- ${NOTES_DEP_FIRST_IDS[$i]}: Bump ${NOTES_DEP_ARTIFACTS[$i]} from $from to $to"
      [[ -z ${NOTES_DEP_REFS[$i]} ]] || line+=" ${NOTES_DEP_REFS[$i]}"
      [[ -z ${NOTES_DEP_AUTHORS[$i]} ]] || line+=" ${NOTES_DEP_AUTHORS[$i]}"
    else
      line="- ${NOTES_DEP_FIRST_LINES[$i]}"
    fi
    NOTES_TEXT+=$'\n'"$line"
  done <<< "$sorted"
}

# ---------------------------------------------------------------------------
# Writing the notes
# ---------------------------------------------------------------------------

# Succeeds if the title (lowercase) of a section is one of those that a bucket joins.
notes::bucket_joins_section() {
  case "$1" in
    FEATURES) [[ $2 == features || $2 == "features & highlights" ]] ;;
    FIXES) [[ $2 == "bug fixes" ]] ;;
    CHORES) [[ $2 == chores || $2 == "chores & maintenance" ]] ;;
    DOCS) [[ $2 == documentation ]] ;;
    *) return 1 ;;
  esac
}

# Prints the bullets of the commits of a bucket.
notes::bucket_bullets() {
  local i
  for ((i = 0; i < ${#NOTES_COMMIT_IDS[@]}; i++)); do
    # an "if", so that the function succeeds when the last commit is in another bucket
    if [[ ${NOTES_COMMIT_BUCKETS[$i]} == "$1" ]]; then
      printf -- '- %s: %s\n' "${NOTES_COMMIT_IDS[$i]}" "${NOTES_COMMIT_MESSAGES[$i]}"
    fi
  done
}

# Adds the bullets of a bucket to the notes, as a section of its own. If the
# changelog has a section of the same kind, they are added to it instead.
#   $1 bucket, $2 title of the section
notes::add_bucket() {
  local bucket="$1" title="$2" bullets i
  bullets=$(notes::bucket_bullets "$bucket")
  [[ -n $bullets ]] || return 0
  for ((i = 0; i < ${#NOTES_SECTION_TITLES[@]}; i++)); do
    if notes::bucket_joins_section "$bucket" "$(notes::normalize_title "${NOTES_SECTION_TITLES[$i]}")"; then
      NOTES_SECTION_EXTRAS[$i]+="${NOTES_SECTION_EXTRAS[$i]:+$'\n'}$bullets"
      return 0
    fi
  done
  notes::add_block "## $title"$'\n'"$bullets"
}

# Adds a block of text to the notes. The blocks are separated by a blank line.
notes::add_block() {
  NOTES_BLOCKS+=("$1")
}

# Adds the "Dependencies" section: a sub-section for each kind of bump.
notes::add_dependencies() {
  local text="" kind bucket title
  for kind in "DEP_RT|⚙️ Runtime dependencies" "DEP_TEST|🧪 Test dependencies" \
      "DEP_MVN|🔧 Maven plugins" "DEP_GHA|🪄 Github actions & workflow"; do
    bucket="${kind%%|*}"
    title="${kind#*|}"
    [[ -n $(notes::bucket_bullets "$bucket") ]] || continue
    notes::collect_bumps "$bucket"
    NOTES_TEXT="### $title"
    notes::render_bumps
    text+="${text:+$'\n\n'}$NOTES_TEXT"
  done
  [[ -z $text ]] || notes::add_block "## 📦 Dependencies"$'\n'"$text"
}

# Adds the "Build & Packaging" section, with its sub-sections for the YAML files and the scripts.
notes::add_build() {
  local core yaml scripts text="## 🏗️ Build & Packaging"
  core=$(notes::bucket_bullets BUILD_CORE)
  yaml=$(notes::bucket_bullets BUILD_YAML)
  scripts=$(notes::bucket_bullets BUILD_SCRIPTS)
  [[ -n $core$yaml$scripts ]] || return 0
  [[ -z $core ]] || text+=$'\n'"$core"
  if [[ -n $yaml ]]; then
    [[ -z $core ]] || text+=$'\n'   # a blank line between the bullets and the sub-section
    text+=$'\n'"### 📜 yaml files"$'\n'"$yaml"
  fi
  if [[ -n $scripts ]]; then
    [[ -z $core$yaml ]] || text+=$'\n'
    text+=$'\n'"### 🧰 scripts"$'\n'"$scripts"
  fi
  notes::add_block "$text"
}

# Prints a bullet without its hash, its subject starting with a capital unless it
# starts with a name such as "isEmpty" or "pom.xml", and long hashes shortened.
notes::uniform_bullet() {
  local line="$1"
  local hash_re='^([-*] )[0-9a-fA-F]{7,40}:[[:space:]]+(.*)$'
  local word_re='^([-*] (\*\*[^*]+\*\*: )?)([a-z])([a-z]*( .*)?)$'
  [[ $line =~ $hash_re ]] && line="${BASH_REMATCH[1]}${BASH_REMATCH[2]}"
  if [[ $line =~ $word_re ]]; then
    local prefix="${BASH_REMATCH[1]}" first="${BASH_REMATCH[3]}" rest="${BASH_REMATCH[4]}"
    line="$prefix$(printf '%s' "$first" | tr '[:lower:]' '[:upper:]')$rest"
  fi
  printf '%s' "$line" | sed -E 's/[[:space:]]*\[(skip ci|ci skip)\]//g; s/(^|[^0-9a-f/])([0-9a-f]{7})[0-9a-f]{33}($|[^0-9a-f])/\1\2\3/g'
}

# Reads the changelog from the standard input and prints the release notes.
#   NOTES_POM_FILE: pom.xml whose test dependencies are listed apart (optional)
notes::format() {
  local input i
  input=$(cat)
  NOTES_SECTION_TITLES=() NOTES_SECTION_BODIES=() NOTES_SECTION_EXTRAS=()
  NOTES_COMMIT_IDS=() NOTES_COMMIT_MESSAGES=() NOTES_COMMIT_TEXTS=()
  NOTES_COMMIT_BUCKETS=() NOTES_COMMIT_REFS=() NOTES_COMMIT_URLS=()
  NOTES_BLOCKS=()

  notes::load_test_tokens "${NOTES_POM_FILE:-}"
  notes::read_changelog "$input"
  for ((i = 0; i < ${#NOTES_COMMIT_IDS[@]}; i++)); do
    NOTES_COMMIT_BUCKETS[$i]=$(notes::classify "${NOTES_COMMIT_TEXTS[$i]}")
  done

  notes::add_bucket FEATURES "✨ Features & highlights"
  notes::add_bucket FIXES "🐞 Bug fixes"
  notes::add_bucket IMPROVEMENTS "🧩 Improvements"
  notes::add_dependencies
  notes::add_bucket CHORES "🧹 Chores & Maintenance"
  notes::add_build
  notes::add_bucket DOCS "📚 Documentation"

  # the sections of the changelog first, then the others
  local out="" block line
  for ((i = 0; i < ${#NOTES_SECTION_TITLES[@]}; i++)); do
    block="## $(notes::decorate_title "${NOTES_SECTION_TITLES[$i]}")"$'\n'"${NOTES_SECTION_BODIES[$i]}"
    [[ -z ${NOTES_SECTION_EXTRAS[$i]} ]] || block+=$'\n'"${NOTES_SECTION_EXTRAS[$i]}"
    out+="${out:+$'\n\n'}$block"
  done
  for block in "${NOTES_BLOCKS[@]}"; do
    out+="${out:+$'\n\n'}$block"
  done

  # one reference per pull request on every bullet
  while IFS= read -r line; do
    if notes::is_bullet "$line"; then
      line=$(notes::clean_pull_request_refs "$line")
      line=$(notes::uniform_bullet "$line")
    fi
    printf '%s\n' "$line"
  done <<< "$out"
}
