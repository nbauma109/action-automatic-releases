#!/usr/bin/env bash
# Semantic versions (https://semver.org): validation and precedence.

# Prints the version of a tag name such as "v1.2.3-rc.1+build", without the
# leading "v" and without the build metadata ("1.2.3-rc.1").
# Fails if the tag is not a semantic version.
semver::parse() {
  local tag="${1#v}"
  local pattern='^([0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?)(\+[0-9A-Za-z.-]+)?$'
  [[ $tag =~ $pattern ]] || return 1
  echo "${BASH_REMATCH[1]}"
}

# Compares two identifiers of a pre-release ("rc", "1"): the numeric ones are
# compared as numbers and come before the others, which are compared as text.
# Prints -1, 0 or 1.
semver::compare_identifiers() {
  local a="$1" b="$2"
  local a_numeric=false b_numeric=false
  [[ $a =~ ^[0-9]+$ ]] && a_numeric=true
  [[ $b =~ ^[0-9]+$ ]] && b_numeric=true

  if [[ $a_numeric == true && $b_numeric == true ]]; then
    # 10# forces base 10, so that "08" is not read as an invalid octal number
    (( 10#$a < 10#$b )) && { echo -1; return; }
    (( 10#$a > 10#$b )) && { echo 1; return; }
  elif [[ $a_numeric == true ]]; then
    echo -1; return
  elif [[ $b_numeric == true ]]; then
    echo 1; return
  else
    [[ $a < $b ]] && { echo -1; return; }
    [[ $a > $b ]] && { echo 1; return; }
  fi
  echo 0
}

# Compares the pre-release parts of two versions ("rc.1", "" for none).
# A version without pre-release comes after the one with. Prints -1, 0 or 1.
semver::compare_prereleases() {
  local a="$1" b="$2"
  [[ -z $a && -z $b ]] && { echo 0; return; }
  [[ -z $a ]] && { echo 1; return; }
  [[ -z $b ]] && { echo -1; return; }

  local a_ids b_ids
  IFS=. read -r -a a_ids <<< "$a"
  IFS=. read -r -a b_ids <<< "$b"
  local i=0 result
  while (( i < ${#a_ids[@]} && i < ${#b_ids[@]} )); do
    result=$(semver::compare_identifiers "${a_ids[$i]}" "${b_ids[$i]}")
    [[ $result != 0 ]] && { echo "$result"; return; }
    i=$((i + 1))
  done
  # the longer pre-release comes after the shorter one it starts with
  (( ${#a_ids[@]} < ${#b_ids[@]} )) && { echo -1; return; }
  (( ${#a_ids[@]} > ${#b_ids[@]} )) && { echo 1; return; }
  echo 0
}

# Compares two versions, as printed by semver::parse. Prints -1, 0 or 1.
semver::compare() {
  local a="$1" b="$2"
  local a_core="${a%%-*}" b_core="${b%%-*}"
  local a_pre="" b_pre=""
  [[ $a == *-* ]] && a_pre="${a#*-}"
  [[ $b == *-* ]] && b_pre="${b#*-}"

  local a_parts b_parts i
  IFS=. read -r -a a_parts <<< "$a_core"
  IFS=. read -r -a b_parts <<< "$b_core"
  for i in 0 1 2; do
    (( 10#${a_parts[$i]} < 10#${b_parts[$i]} )) && { echo -1; return; }
    (( 10#${a_parts[$i]} > 10#${b_parts[$i]} )) && { echo 1; return; }
  done
  semver::compare_prereleases "$a_pre" "$b_pre"
}

# Reads tag names, one per line, and prints the most recent one that comes
# before the given version. Prints nothing if there is none.
# The tags that are not semantic versions are ignored.
semver::latest_before() {
  local current="$1"
  local best_tag="" best_version="" tag version
  while IFS= read -r tag; do
    version=$(semver::parse "$tag") || continue
    [[ $(semver::compare "$version" "$current") == -1 ]] || continue
    if [[ -z $best_version || $(semver::compare "$version" "$best_version") == 1 ]]; then
      best_tag="$tag"
      best_version="$version"
    fi
  done
  [[ -z $best_tag ]] || echo "$best_tag"
}
