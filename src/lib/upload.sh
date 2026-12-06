#!/usr/bin/env bash
# Uploads the files of a release.

# Prints the md5 hash of a file.
upload::md5() {
  if command -v md5sum > /dev/null; then
    md5sum "$1" | cut -d ' ' -f 1
  else
    md5 -q "$1"   # macOS
  fi
}

# Prints the files that match a glob pattern, such as "dist/*.jar" or "**/*.zip".
# "**" matches any number of directories where the shell supports it (bash 4).
upload::expand_glob() {
  local pattern="$1" path
  shopt -s nullglob globstar 2> /dev/null || shopt -s nullglob
  # the pattern has to be expanded by the shell, so it is not quoted
  # shellcheck disable=SC2086
  for path in $pattern; do
    [[ -f $path ]] && echo "$path"
  done
  shopt -u nullglob globstar 2> /dev/null || true
}

# Uploads a file. If the upload fails (a file of that name is already attached
# to the release, for instance), it is tried again with the md5 hash of the file
# in its name.
#   $1 upload URL of the release, $2 file
upload::file() {
  local upload_url="$1" file="$2"
  local name base extension
  name=$(basename "$file")
  log::info "Uploading: $file"
  if github::upload_asset "$upload_url" "$file" "$name"; then
    return 0
  fi

  log::info "Problem uploading $file as a release asset. Will retry with the md5 hash appended to the filename."
  extension=""
  base="$name"
  if [[ $name == ?*.* ]]; then
    extension=".${name##*.}"
    base="${name%.*}"
  fi
  github::upload_asset "$upload_url" "$file" "$base-$(upload::md5 "$file")$extension"
}

# Uploads the files that match the patterns of a list, one pattern per line.
#   $1 upload URL of the release, $2 the patterns
upload::files() {
  local upload_url="$1" patterns="$2" pattern file found
  log::group "Uploading release artifacts"
  while IFS= read -r pattern; do
    [[ -n $pattern ]] || continue
    found=false
    while IFS= read -r file; do
      found=true
      upload::file "$upload_url" "$file"
    done < <(upload::expand_glob "$pattern")
    [[ $found == true ]] || log::error "$pattern doesn't match any files"
  done <<< "$patterns"
  log::endgroup
}
