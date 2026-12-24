#!/usr/bin/env bash
# Manual opt-in, synthetic transport only. No Docker, database, provider or hosted action.
set -Eeuo pipefail
set +x
die() { printf 'Synthetic transport QA: %s\n' "$1" >&2; exit 1; }
[[ "${PAPELEMI_RUN_SYNTHETIC_TRANSPORT_QA:-}" == 1 && "${GITHUB_ACTIONS:-}" == true && "${RUNNER_OS:-}" == Linux && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]] || die "requires explicit opt-in on disposable GitHub-hosted Linux"
[[ "$(id -u)" != 0 && "${PAPELEMI_QA_EXPECT_SHA:-}" =~ ^[a-f0-9]{40}$ && "$(git rev-parse HEAD)" == "$PAPELEMI_QA_EXPECT_SHA" ]] || die "pin the reviewed exact checkout SHA as unprivileged runner"
[[ -z "$(git status --porcelain --untracked-files=no)" ]] || die "tracked worktree not clean"
for c in git tar bun node ip curl sudo unshare setpriv mount findmnt readlink realpath stat timeout setsid; do command -v "$c" >/dev/null || die "missing prerequisite $c"; done
[[ "$(env -i PATH="$PATH" HOME="$HOME" bun --version)" == 1.3.14 ]] || die "Bun version drift"
env -i PATH="$PATH" HOME="$HOME" node -e 'if(Number(process.versions.node.split(".")[0])<22)process.exit(1)' || die "Node 22+ required"
sudo -n true || die "noninteractive sudo unavailable"
[[ -d "${RUNNER_TEMP:-}" ]] || die "runner temp directory unavailable"
runner_temp="$(realpath "$RUNNER_TEMP")"
case "$runner_temp/" in /tmp/*|/run/*|/var/run/*|/var/tmp/*|/dev/shm/*) die "staging path must remain outside private socket mounts";; esac
[[ "$runner_temp" != / && "$(stat -c %u "$runner_temp")" == "$(id -u)" ]] || die "runner temp ownership/path mismatch"
root="$(mktemp -d "$runner_temp/papelemi-transport-qa.XXXXXX")"
repo="$root/repo"; mkdir -p "$repo" "$root/home" "$root/pw"
runner_uid="$(id -u)"; runner_gid="$(id -g)"; qa_path="$PATH"; original_home="$HOME"
parent_mnt="$(readlink /proc/self/ns/mnt)"; parent_net="$(readlink /proc/self/ns/net)"
trap 'rm -rf -- "$root"' EXIT
git archive "$PAPELEMI_QA_EXPECT_SHA" | tar -x -C "$repo"
cd "$repo"
[[ -z "$(find . \( -name '.env' -o -name '.env.*' -o -path './supabase/.temp' \) -print)" ]] || die "dotenv or linked metadata present in archived source"
# Setup tools only, with an empty environment, isolated HOME, no provider credentials.
# No application or database command is executed in the host namespace.
env -i PATH="$qa_path" HOME="$root/home" CI=true bun install --frozen-lockfile --ignore-scripts >"$root/deps.log" 2>&1 || die "locked dependency install failed"
env -i PATH="$qa_path" HOME="$root/home" node -e 'if(JSON.parse(require("node:fs").readFileSync("node_modules/@playwright/test/package.json","utf8")).version!=="1.59.0")process.exit(1)' || die "Playwright version drift"
[[ -f node_modules/@playwright/test/cli.js ]] || die "pinned Playwright CLI absent"
env -i PATH="$qa_path" HOME="$root/home" CI=true PLAYWRIGHT_BROWSERS_PATH="$root/pw" node node_modules/@playwright/test/cli.js install --with-deps chromium >"$root/browser-install.log" 2>&1 || die "Chromium setup failed"
# A new network namespace AND private mount namespace; no host socket bridge.
# Root performs only the namespace setup, then drops all groups/capabilities and no-new-privs.
sudo unshare --net --mount --propagation private -- bash -euc '
  [[ "$(readlink /proc/self/ns/mnt)" != "$1" && "$(readlink /proc/self/ns/net)" != "$2" ]]
  ip link set lo up
  [[ "$(ip -o link show | wc -l)" -eq 1 ]]
  ! ip -4 route get 198.51.100.1 >/dev/null 2>&1
  ! ip -6 route get 2001:db8::1 >/dev/null 2>&1
  [[ "$(readlink -f /var/run)" == /run ]]
  # Mount changes are private to this namespace; staged repo resides outside these paths.
  mount -t tmpfs -o mode=0755,nosuid,nodev,noexec papelemi-qa-run /run
  mount -t tmpfs -o mode=1777,nosuid,nodev papelemi-qa-tmp /tmp
  mount -t tmpfs -o mode=1777,nosuid,nodev papelemi-qa-var-tmp /var/tmp
  mount -t tmpfs -o mode=1777,nosuid,nodev,noexec papelemi-qa-shm /dev/shm
  for target in /run /tmp /var/tmp /dev/shm; do
    [[ "$(findmnt -n -o TARGET --target "$target")" == "$target" && "$(findmnt -n -o FSTYPE --target "$target")" == tmpfs ]]
    printf "%s" "private-qa-mount" > "$target/.papelemi-qa-private-mount"
    chmod 0444 "$target/.papelemi-qa-private-mount"
  done
  exec setpriv --reuid="$3" --regid="$4" --clear-groups --no-new-privs --inh-caps=-all --ambient-caps=-all --bounding-set=-all \
    env -i PATH="$5" HOME="$6" bash "$7" "$8" "$3" "$4" "$1" "$2" "$9"
' _ "$parent_mnt" "$parent_net" "$runner_uid" "$runner_gid" "$qa_path" "$root/home" "$repo/scripts/qa-local/papelemi-ssr-synthetic-runtime.sh" "$root" "$original_home" || die "namespace/privilege/preflight/SSR browser proof failed (raw logs not published)"
[[ -s "$root/result.json" ]] || die "missing synthetic transport result"
cat "$root/result.json"
