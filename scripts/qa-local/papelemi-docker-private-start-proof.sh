#!/usr/bin/env bash
# R4.2a: root daemon startup-only proof on an ephemeral GitHub-hosted runner.
# No Docker host socket commands, image pulls/loads, containers, Supabase, credentials or app.
set -Eeuo pipefail
set +x
die(){ printf 'QA_R42A_FAIL %s\n' "$1" >&2;exit 1; }
[[ "${PAPELEMI_RUN_PRIVATE_DAEMON_PROOF:-}" == 1 && "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted &&
    "${RUNNER_OS:-}" == Linux && "${GITHUB_REF:-}" == refs/heads/test/papelemi-local-ssr-qa-20261224 && "$(id -u)" != 0 ]] || die scope
[[ "${PAPELEMI_QA_EXPECT_SHA:-}" =~ ^[a-f0-9]{40}$ && "$(git rev-parse HEAD)" == "$PAPELEMI_QA_EXPECT_SHA" ]] || die sha
[[ -z "$(git status --porcelain --untracked-files=no)" ]] || die worktree
for cmd in sudo unshare mount ip stat readlink grep awk realpath docker dockerd containerd ctr timeout; do command -v "$cmd" >/dev/null || die prerequisites; done
sudo -n true || die sudo
[[ "$(uname -m)" == x86_64 ]] || die architecture
repo="$(pwd -P)"; home="$(realpath "$HOME")"
[[ "$repo" == "$home/"* && "$home" =~ ^/home/[A-Za-z0-9._-]+$ && -d "$home" && ! -L "$home" ]] || die runner-home
runtime="$repo/scripts/qa-local/papelemi-docker-private-start-runtime.sh"
[[ -f "$runtime" && ! -L "$runtime" ]] || die runtime-file
# Container runtime tools must be the runner image binaries, not wrappers from the checkout.
for cmd in docker dockerd containerd ctr; do
  bin="$(realpath "$(command -v "$cmd")")"
  [[ "$bin" =~ ^/usr/(s?bin)/[A-Za-z0-9._-]+$ && -x "$bin" ]] || die binary-location
done
# Only kernel namespace setup runs before the inner proof. The child receives no inherited
# token, credential, proxy setting, runtime socket, workflow environment or checkout path data.
parent_net="$(readlink /proc/self/ns/net)";parent_mnt="$(readlink /proc/self/ns/mnt)";parent_pid="$(readlink /proc/self/ns/pid)"
sudo -n env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root \
  unshare --net --mount --propagation private --pid --fork --mount-proc \
  bash "$runtime" "$parent_net" "$parent_mnt" "$parent_pid" "$home" || die isolated-startup
