#!/usr/bin/env bash
# Manual opt-in, synthetic transport only. No Docker, database, provider or hosted action.
set -Eeuo pipefail
set +x
die() { printf 'Synthetic transport QA: %s\n' "$1" >&2; exit 1; }
[[ "${PAPELEMI_RUN_SYNTHETIC_TRANSPORT_QA:-}" == 1 && "${GITHUB_ACTIONS:-}" == true && "${RUNNER_OS:-}" == Linux && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]] || die "requires explicit opt-in on disposable GitHub-hosted Linux"
[[ "$(id -u)" != 0 && "${PAPELEMI_QA_EXPECT_SHA:-}" =~ ^[a-f0-9]{40}$ && "$(git rev-parse HEAD)" == "$PAPELEMI_QA_EXPECT_SHA" ]] || die "pin the reviewed exact checkout SHA as unprivileged runner"
[[ -z "$(git status --porcelain --untracked-files=no)" ]] || die "tracked worktree not clean"
for c in git tar bun node ip curl sudo unshare runuser timeout setsid; do command -v "$c" >/dev/null || die "missing prerequisite $c"; done
[[ "$(env -i PATH="$PATH" HOME="$HOME" bun --version)" == 1.3.14 ]] || die "Bun version drift"
node -e 'if(Number(process.versions.node.split(".")[0])<22)process.exit(1)' || die "Node 22+ required"
sudo -n true || die "noninteractive sudo unavailable"
root="$(mktemp -d /tmp/papelemi-transport-qa.XXXXXX)"
repo="$root/repo"; mkdir -p "$repo" "$root/home" "$root/pw"
runner="$(id -un)"; qa_path="$PATH"
trap 'rm -rf -- "$root"' EXIT
git archive "$PAPELEMI_QA_EXPECT_SHA" | tar -x -C "$repo"
cd "$repo"
[[ -z "$(find . \( -name '.env' -o -name '.env.*' -o -path './supabase/.temp' \) -print)" ]] || die "dotenv or linked metadata present in archived source"
# Setup tools only, with an empty environment, isolated HOME, no provider credentials.
# No application or database command is executed in the host namespace.
env -i PATH="$qa_path" HOME="$root/home" CI=true bun install --frozen-lockfile >"$root/deps.log" 2>&1 || die "locked dependency install failed"
node -e 'if(JSON.parse(require("node:fs").readFileSync("node_modules/@playwright/test/package.json","utf8")).version!=="1.59.0")process.exit(1)' || die "Playwright version drift"
env -i PATH="$qa_path" HOME="$root/home" CI=true PLAYWRIGHT_BROWSERS_PATH="$root/pw" bunx playwright install --with-deps chromium >"$root/browser-install.log" 2>&1 || die "Chromium setup failed"
# A new network namespace is the isolation boundary, not HTTP mocking alone.
# No Docker, host proxy, Unix socket bridge, DB CLI, firewall changes or external runtime network.
sudo unshare --net -- bash -euc '
  ip link set lo up
  [[ "$(ip -o link show | wc -l)" -eq 1 ]]
  ! ip -4 route get 198.51.100.1 >/dev/null 2>&1
  ! ip -6 route get 2001:db8::1 >/dev/null 2>&1
  exec runuser -u "$1" -- env -i PATH="$2" HOME="$3" bash "$4" "$5"
' _ "$runner" "$qa_path" "$root/home" "$repo/scripts/qa-local/papelemi-ssr-synthetic-runtime.sh" "$root" || die "namespace/preflight/SSR browser proof failed (raw logs not published)"
[[ -s "$root/result.json" ]] || die "missing synthetic transport result"
cat "$root/result.json"
