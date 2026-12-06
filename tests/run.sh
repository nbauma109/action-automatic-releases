#!/usr/bin/env bash
# Runs all the tests: tests/run.sh

if (( BASH_VERSINFO[0] < 5 )); then
  echo "The tests need bash 5 or later, not $BASH_VERSION." >&2
  exit 1
fi

cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1
status=0
for test_file in *_test.sh; do
  echo "# $test_file"
  bash "$test_file" || status=1
done
exit $status
