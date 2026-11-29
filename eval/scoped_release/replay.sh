#!/usr/bin/env bash
set -euo pipefail

root=$(git rev-parse --show-toplevel)
root_head=$(git rev-parse HEAD)
fixture="$root/eval/scoped_release/reviewer"
output=${1:-$(mktemp -d)}
mkdir -p "$output"
output=$(cd "$output" && pwd)
runner=$(mktemp -d)
trap 'rm -rf "$runner"' EXIT

# Use one set of scripts and the original freeze for both arms. Work on
# independent checkouts so this can be run from a checkout with local edits.
git clone -q --shared --no-checkout "$root" "$runner/repo"
cd "$runner/repo"
for arm in baseline candidate; do
  if [[ $arm == baseline ]]; then
    git checkout -q --detach bdc0432f9bd79cf908860d0306991e0db885b096
    test "$(git rev-parse HEAD^{tree})" = bda7d8b7f8bc8e6924d51039ea37f475c50a0892
  else
    git checkout -q --detach "$root_head"
  fi
  cp "$fixture/"*_test.dart apps/agp/test/
  (
    cd apps/agp
    flutter pub get --offline
    for suite in independent supplement selection; do
      mkdir -p "$output/$arm/$suite"
      REVIEW_FREEZE="$fixture/freeze.json" REVIEW_OUT="$output/$arm/$suite" \
        flutter test --no-pub --reporter expanded "test/${suite}_review_test.dart" \
        > "$output/$arm/$suite.log" 2>&1
    done
    if [[ $arm == candidate ]]; then
      mkdir -p "$output/$arm/novel"
      SCOPED_NOVEL_OUT="$output/$arm/novel" flutter test --no-pub --reporter expanded \
        test/desktop_scoped_release_test.dart > "$output/$arm/novel.log" 2>&1
    fi
  )
done
echo "$output"
