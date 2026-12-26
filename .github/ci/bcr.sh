#!/usr/bin/env bash
set -euo pipefail
source .github/ci/setup.sh
python3 tests/validate_bcr.py
cd tests/bcr
# tests/bcr consumes @watchman with the host rules_cc toolchain (no hermetic
# @llvm or @watchman_development), so use BuildBuddy for remote cache + BES only
# and execute locally on the runner.
remote_cache_only_flags=()
if [[ -n "${BUILDBUDDY_ARTIFACTS_DIRECTORY:-}" ]]; then
  remote_cache_only_flags=(
    --remote_executor=
    --extra_execution_platforms=
    --platforms=
    --jobs=auto
  )
fi
bazel build \
  --registry="file://$GITHUB_WORKSPACE/bcr" \
  --registry=https://bcr.bazel.build \
  --incompatible_autoload_externally=+@rules_cc \
  ${remote_cache_only_flags[@]+"${remote_cache_only_flags[@]}"} \
  @watchman//:watchman

