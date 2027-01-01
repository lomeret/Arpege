#!/usr/bin/env bash
# Checks that commit messages follow Conventional Commits: release-please
# silently ignores the others, so their changes would miss the release.
#
#   check_commits.sh <base> <head> [pull request title]   (CI)
#   check_commits.sh --subject <subject>                  (commit-msg hook)
set -euo pipefail

TYPES='feat|fix|perf|refactor|docs|test|build|ci|chore|style|revert'
PATTERN="^(${TYPES})(\([^()]+\))?!?: [^ ].*"

if [ "$1" = "--subject" ]; then
  subjects=$2
else
  subjects=$(git log --no-merges --format=%s "$1..$2")
  # The title becomes the commit message when the pull request is squashed.
  if [ -n "${3:-}" ]; then subjects+=$'\n'"$3"; fi
fi

failed=0
while IFS= read -r subject; do
  if [ -n "$subject" ] && ! [[ "$subject" =~ $PATTERN ]]; then
    echo "Invalid message: $subject"
    failed=1
  fi
done <<< "$subjects"

if [ "$failed" = 1 ]; then
  echo
  echo "Expected: type: description, type(scope): description, or type!: description"
  echo "Types: ${TYPES//|/, }"
fi
exit "$failed"
