#!/usr/bin/env bash
# Manual opt-in, synthetic transport only. No Docker, database, provider or hosted action.
set -Eeuo pipefail
set +x
die() { printf 'Synthetic transport QA: %s\n' "$1" >&2; exit 1; }
[[ "${PAPELEMI_RUN_SYNTHETIC_TRANSPORT_QA:-}" == 1 && "${GITHUB_ACTIONS:-}" == true && "${RUNNER_OS:-}" == Linux && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]] || die "requires explicit opt-in on disposable GitHub-hosted Linux"
[[ "${GITHUB_REF:-}" == refs/heads/feat/papelemi-checkout-requote-f31-20261231 ]] || die "exclusive F3.1 branch required"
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
# Setup is not part of the QA proof; classify only fixed reasons and never print raw installer logs.
classify_setup() {
  local log="$1" reason="unknown"
  if grep -Eqi 'unsupported|not supported|unsupported platform' "$log"; then reason="unsupported-platform"
  elif grep -Eqi 'E: Unable to locate package|has no installation candidate|unmet dependencies' "$log"; then reason="apt-package"
  elif grep -Eqi 'Could not resolve|ENOTFOUND|EAI_AGAIN|Temporary failure resolving' "$log"; then reason="setup-dns"
  elif grep -Eqi 'ECONNRESET|ETIMEDOUT|status code (403|404|429|5[0-9][0-9])|Download failed' "$log"; then reason="setup-download"
  elif grep -Eqi 'permission denied|operation not permitted|sudo:' "$log"; then reason="setup-permission"
  fi
  printf 'PAPELEMI_F31_SETUP_REASON=%s\n' "$reason" >&2
}
env -i PATH="$qa_path" HOME="$root/home" CI=true PLAYWRIGHT_BROWSERS_PATH="$root/pw" node node_modules/@playwright/test/cli.js install-deps chromium >"$root/browser-deps.log" 2>&1 || { classify_setup "$root/browser-deps.log"; die "Chromium dependency setup failed"; }
env -i PATH="$qa_path" HOME="$root/home" CI=true PLAYWRIGHT_BROWSERS_PATH="$root/pw" node node_modules/@playwright/test/cli.js install chromium >"$root/browser-install.log" 2>&1 || { classify_setup "$root/browser-install.log"; die "Chromium browser setup failed"; }
# A new network namespace AND private mount namespace; no host socket bridge.
# Root performs only the namespace setup, then drops all groups/capabilities and no-new-privs.
sudo -n unshare --net --mount --propagation private -- bash -eus -- "$parent_mnt" "$parent_net" "$runner_uid" "$runner_gid" "$qa_path" "$root/home" "$repo/scripts/qa-f31/runtime.sh" "$root" "$original_home" <<'QA_NS' || die "namespace/privilege/preflight/SSR browser proof failed (raw logs not published)"
fail(){ echo "Synthetic QA namespace: $1" >&2; exit 1; }
pass(){ echo "Synthetic QA namespace passed: $1"; }
[[ "$(readlink /proc/self/ns/mnt)" != "$1" && "$(readlink /proc/self/ns/net)" != "$2" ]] || fail namespace-identities
pass namespace-identities
ip link set lo up || fail lo-up
[[ "$(ip -o link show | wc -l)" -eq 1 ]] || fail extra-interface
if ip -4 route get 198.51.100.1 >/dev/null 2>&1 || ip -6 route get 2001:db8::1 >/dev/null 2>&1; then fail nonlocal-route; fi
pass loopback-only
[[ "$(readlink -f /var/run)" == /run ]] || fail run-alias
visible_private_tmpfs() {
  local target="$1" source="$2" fd id
  exec {fd}<"$target" || return 1
  id="$(awk '$1=="mnt_id:"{print $2}' "/proc/$$/fdinfo/$fd")"
  exec {fd}<&-
  [[ "$id" =~ ^[0-9]+$ ]] || return 1
  awk -v id="$id" -v target="$target" -v source="$source" '
    $1==id && $5==target {
      for(i=7;i<=NF;i++) {
        if($i ~ /^(shared:|master:|propagate_from:)/) bad=1
        if($i=="-"){
          opts=","$6","
          if($(i+1)=="tmpfs" && $(i+2)==source && opts ~ /,nosuid,/ && opts ~ /,nodev,/ &&
             ((target!="/run" && target!="/dev/shm") || opts ~ /,noexec,/)) good=1
          break
        }
      }
      seen++
    }
    END {exit !(seen==1&&good&&!bad)}' /proc/$$/mountinfo
}
private_mount_source() {
  case "$1" in /run) echo papelemi-qa-run;; /tmp) echo papelemi-qa-tmp;; /var/tmp) echo papelemi-qa-var-tmp;; /dev/shm) echo papelemi-qa-shm;; *) return 1;; esac
}
# Mount changes are private to this namespace; staged repo resides outside these paths.
for target in /run /tmp /var/tmp /dev/shm; do
  case "$target" in /run) opts=mode=0755,nosuid,nodev,noexec;; /dev/shm) opts=mode=1777,nosuid,nodev,noexec;; *) opts=mode=1777,nosuid,nodev;; esac
  source="$(private_mount_source "$target")" || fail mount-source
  mount -t tmpfs -o "$opts" "$source" "$target" || fail "mount-$target"
  visible_private_tmpfs "$target" "$source" || fail "visible-private-mount-$target"
  printf "%s" "private-qa-mount" > "$target/.papelemi-qa-private-mount" || fail "marker-$target"
  chmod 0444 "$target/.papelemi-qa-private-mount" || fail "mode-$target"
  pass "mount-$target"
done
echo "Synthetic QA namespace: setpriv"
exec setpriv --reuid="$3" --regid="$4" --clear-groups --no-new-privs --inh-caps=-all --ambient-caps=-all --bounding-set=-all \
  env -i PATH="$5" HOME="$6" bash "$7" "$8" "$3" "$4" "$1" "$2" "$9"
QA_NS
[[ -s "$root/result.json" ]] || die "missing synthetic transport result"
cat "$root/result.json"
