#!/usr/bin/env bash
# Runs all the tests: tests/run.sh

cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1
status=0
for test_file in *_test.sh; do
  echo "# $test_file"
  bash "$test_file" || status=1
done
exit $status
