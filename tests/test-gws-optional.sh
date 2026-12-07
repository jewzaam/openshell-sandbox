#!/bin/bash
# A failed gws login must not abort sandbox create/refresh: ensure_gws_creds
# warns and returns 0 (gws is rarely used inside a sandbox).
#
# Run: tests/test-gws-optional.sh

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
# shellcheck disable=SC1091 # tests/isolate.sh: fail-closed fakes, scratch HOME
source "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "${TMP}/bin"
printf '#!/bin/bash\nexit 1\n' > "${TMP}/bin/gws"
chmod +x "${TMP}/bin/gws"
export PATH="${TMP}/bin:${PATH}" HOME="${TMP}/home"
mkdir -p "$HOME"

export GWS_SANDBOX_SCOPES=x # read by the sourced ensure_gws_creds
# shellcheck disable=SC1090
source <(sed -n '/^ensure_gws_creds() {/,/^}/p' "${REPO_ROOT}/scripts/sandbox.sh")

fail=0
# No credentials yet: login fails.
ensure_gws_creds 2>"${TMP}/err" || { echo "FAIL: missing creds aborted"; fail=1; }
grep -q "continuing without gws" "${TMP}/err" || { echo "FAIL: no warning"; fail=1; }
# Stale credentials: status fails, re-login fails.
touch "${HOME}/.config/gws/sandbox/credentials.enc"
ensure_gws_creds 2>/dev/null || { echo "FAIL: expired creds aborted"; fail=1; }

[[ $fail -eq 0 ]] && echo "PASS: gws failure is non-fatal"
exit "$fail"
