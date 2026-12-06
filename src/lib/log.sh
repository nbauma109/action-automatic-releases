#!/usr/bin/env bash
# Logging through GitHub Actions workflow commands.
# https://docs.github.com/en/actions/reference/workflow-commands-for-github-actions

# Folds the log lines that follow, up to log::endgroup, under a title.
log::group() { echo "::group::$*"; }
log::endgroup() { echo "::endgroup::"; }

log::info() { echo "$*"; }
log::debug() { echo "::debug::$*"; }
log::warning() { echo "::warning::$*"; }
log::error() { echo "::error::$*"; }

# Reports an error and stops the action.
log::die() {
  log::error "$*"
  exit 1
}
