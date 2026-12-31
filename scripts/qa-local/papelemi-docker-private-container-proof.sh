#!/usr/bin/env bash
# R4.2b: root daemon startup-only proof on an ephemeral GitHub-hosted runner.
# No Docker host socket commands, image pulls/loads, containers, Supabase, credentials or app.
set -Eeuo pipefail
set +x
die(){ printf 'QA_R42B_FAIL %s\n' "$1" >&2;exit 1; }
[[ "${PAPELEMI_RUN_PRIVATE_CONTAINER_PROOF:-}" == 1 && "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted &&
    "${RUNNER_OS:-}" == Linux && "${GITHUB_REF:-}" == refs/heads/test/papelemi-local-ssr-qa-20261224 && "$(id -u)" != 0 ]] || die scope
[[ "${PAPELEMI_QA_EXPECT_SHA:-}" =~ ^[a-f0-9]{40}$ && "$(git rev-parse HEAD)" == "$PAPELEMI_QA_EXPECT_SHA" ]] || die sha
[[ -z "$(git status --porcelain --untracked-files=no)" ]] || die worktree
for cmd in sudo unshare mount ip stat readlink grep awk realpath docker dockerd containerd ctr timeout jq sha256sum curl getent python3; do command -v "$cmd" >/dev/null || die prerequisites; done
sudo -n true || die sudo
[[ "$(uname -m)" == x86_64 ]] || die architecture
repo="$(pwd -P)"; home="$(realpath "$HOME")"
[[ "$repo" == "$home/"* && "$home" =~ ^/home/[A-Za-z0-9._-]+$ && -d "$home" && ! -L "$home" ]] || die runner-home
runtime="$repo/scripts/qa-local/papelemi-docker-private-container-runtime.sh"
[[ -f "$runtime" && ! -L "$runtime" ]] || die runtime-file
# Container runtime tools must be the runner image binaries, not wrappers from the checkout.
for cmd in docker dockerd containerd ctr; do
  bin="$(realpath "$(command -v "$cmd")")"
  [[ "$bin" =~ ^/usr/(s?bin)/[A-Za-z0-9._-]+$ && -x "$bin" ]] || die binary-location
done
# Download exclusively the immutable official image before runtime, with empty Docker config.
# The runner host daemon is used only for the public pull/inspect/save (no containers or tags).
# The private daemon never sees the host socket; only an immutable tar through a verified regular-file descriptor.
image='docker.io/library/busybox@sha256:aa0fa572d0630601cc88d8f42cd617c4703cef2448bef4a1dbfdcd7c64c39e8a'
digest="${image##*@}"
stage="$(mktemp -d /tmp/pl-r42b.XXXXXX)"
[[ "$stage" =~ ^/tmp/pl-r42b\.[A-Za-z0-9]{6}$ ]] || die setup-temp
trap 'rm -rf -- "$stage"' EXIT
mkdir -m0700 "$stage/home" "$stage/docker-config"
Dhost(){ sudo -n env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME="$stage/home" DOCKER_CONFIG="$stage/docker-config" docker --host unix:///var/run/docker.sock "$@"; }
# Manifest directly queried from Docker Hub official library by the pinned digest.
env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME="$stage/home" DOCKER_CONFIG="$stage/docker-config" docker manifest inspect --verbose "$image" >"$stage/manifest.json" 2>"$stage/manifest.log" || die official-manifest
jq -e --arg digest "$digest" '.Descriptor.digest==$digest and .Descriptor.platform.os=="linux" and .Descriptor.platform.architecture=="amd64" and (.Ref|startswith("docker.io/library/busybox@"))' "$stage/manifest.json" >/dev/null || die official-manifest-descriptor
config_id="$(jq -r '.SchemaV2Manifest.config.digest // .OCIManifest.config.digest // empty' "$stage/manifest.json")"
[[ "$config_id" =~ ^sha256:[a-f0-9]{64}$ ]] || die official-config-digest
Dhost pull --platform linux/amd64 "$image" >"$stage/pull.log" 2>&1 || die official-image-pull
Dhost image inspect "$image" >"$stage/inspect.json" 2>&1 || die official-image-inspect
jq -e --arg id "$config_id" --arg digest "$digest" '
 .|length==1 and .[0].Id==$id and .[0].Architecture=="amd64" and .[0].Os=="linux" and
 (.[0].RepoDigests|any(.=="busybox@"+$digest or .=="docker.io/library/busybox@"+$digest or .=="library/busybox@"+$digest))
' "$stage/inspect.json" >/dev/null || die official-image-id
# No host image tag added; archive selected by the exact config/image ID from the official manifest.
Dhost save "$config_id" >"$stage/image.tar" 2>"$stage/save.log" || die official-image-save
[[ -f "$stage/image.tar" && ! -L "$stage/image.tar" && "$(stat -c %s "$stage/image.tar")" -gt 0 && "$(stat -c %s "$stage/image.tar")" -le 20971520 ]] || die image-size
archive_hash="$(sha256sum "$stage/image.tar" | awk '{print $1}')"
[[ "$archive_hash" =~ ^[a-f0-9]{64}$ ]] || die archive-hash
printf 'QA_R42B_PASS official-manifest-linux-amd64 %s\n' "$digest"
printf 'QA_R42B_PASS archive-sha256 %s\n' "$archive_hash"
# Runtime receives only argv identifiers and a guarded setup archive path; no token or socket.
parent_net="$(readlink /proc/self/ns/net)";parent_mnt="$(readlink /proc/self/ns/mnt)";parent_pid="$(readlink /proc/self/ns/pid)"
sudo -n env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root \
  unshare --net --mount --propagation private --pid --fork --mount-proc \
  bash "$runtime" "$parent_net" "$parent_mnt" "$parent_pid" "$home" "$config_id" "$archive_hash" "$stage/image.tar" </dev/null || die isolated-payload
