#!/usr/bin/env bash
# PROOF ONLY. No database, app, migrations, secrets, or hosted endpoint.
set -Eeuo pipefail
set +x
die() { printf 'QA_NET_FAIL %s\n' "$1" >&2; exit 1; }
[[ "${PAPELEMI_RUN_DOCKER_NET_PROOF:-}" == 1 && "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted && "${RUNNER_OS:-}" == Linux && "$(id -u)" != 0 ]] || die scope
[[ "${PAPELEMI_QA_EXPECT_SHA:-}" =~ ^[a-f0-9]{40}$ && "$(git rev-parse HEAD)" == "$PAPELEMI_QA_EXPECT_SHA" ]] || die sha
[[ -z "$(git status --porcelain --untracked-files=no)" ]] || die worktree
for c in docker dockerd ip sudo timeout jq sha256sum; do command -v "$c" >/dev/null || die prerequisites; done
sudo -n true || die sudo
root="$(mktemp -d /tmp/pl-docker-proof.XXXXXX)"
ns="pl-proof-${root##*.}"
[[ "$root" =~ ^/tmp/pl-docker-proof\.[A-Za-z0-9]{6}$ && "$ns" =~ ^pl-proof-[A-Za-z0-9]{6}$ ]] || die temp-guard
pid=""
D() { sudo -n env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME="$root" docker --host "unix://$root/docker.sock" "$@"; }
N() { sudo -n ip netns exec "$ns" "$@"; }
clean() {
  local rc=$?
  set +e
  if [[ -S "$root/docker.sock" ]]; then
    D rm -f probe target >/dev/null 2>&1
    D network rm proofnet >/dev/null 2>&1
  fi
  if [[ -f "$root/dockerd.pid" ]]; then
    pid="$(sudo cat "$root/dockerd.pid")"
    if [[ "$pid" =~ ^[0-9]+$ && "$(sudo readlink "/proc/$pid/ns/net" 2>/dev/null)" == "$(N readlink /proc/self/ns/net 2>/dev/null)" ]]; then sudo kill -TERM "$pid" 2>/dev/null; fi
    for _ in {1..30}; do sudo kill -0 "$pid" 2>/dev/null || break; sleep 1; done
  fi
  if sudo ip netns list | grep -q "^$ns "; then
    [[ -z "$(sudo ip netns pids "$ns")" ]] || { echo 'QA_NET_FAIL cleanup-processes-retain-namespace'; exit 1; }
    sudo ip netns del "$ns" || exit 1
  elif sudo ip netns list | grep -qx "$ns"; then
    [[ -z "$(sudo ip netns pids "$ns")" ]] || exit 1
    sudo ip netns del "$ns" || exit 1
  fi
  sudo rm -rf -- "/etc/netns/$ns" "$root"
  exit "$rc"
}
trap clean EXIT
image='docker.io/library/busybox@sha256:aa0fa572d0630601cc88d8f42cd617c4703cef2448bef4a1dbfdcd7c64c39e8a'
# Only the pinned public probe image is fetched with the runner's standard Docker BEFORE isolation.
# No repository scripts or containers run during downloads. Do not read host credentials.
sudo env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME="$root" docker --host unix:///var/run/docker.sock pull --platform linux/amd64 "$image" >"$root/pull.log" 2>&1 || die image-pull
sudo env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME="$root" docker --host unix:///var/run/docker.sock tag "$image" pl-qa-probe:local
sudo env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME="$root" docker --host unix:///var/run/docker.sock save pl-qa-probe:local >"$root/image.tar" || die image-save
source_id="$(sudo env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME="$root" docker --host unix:///var/run/docker.sock image inspect -f '{{.Id}}' "$image")"
[[ "$source_id" =~ ^sha256:[a-f0-9]{64}$ ]] || die image-id
sudo ip netns add "$ns"
sudo mkdir -p "/etc/netns/$ns" || die resolver-directory
[[ -d "/etc/netns/$ns" && ! -L "/etc/netns/$ns" ]] || die resolver-directory
printf 'nameserver 192.0.2.53\noptions timeout:1 attempts:1\n' | sudo tee "/etc/netns/$ns/resolv.conf" >/dev/null
N ip link set lo up
[[ "$(N ip -o link show | wc -l)" == 1 ]] || die initial-links
[[ "$(N cat /etc/resolv.conf | head -n1)" == 'nameserver 192.0.2.53' ]] || die resolver
printf '{}\n' >"$root/daemon.json"
# Separate daemon, containerd state, socket, empty config, no default bridge; namespaces have no uplink.
sudo ip netns exec "$ns" env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME="$root" dockerd --config-file "$root/daemon.json" --host "unix://$root/docker.sock" --pidfile "$root/dockerd.pid" --data-root "$root/data" --exec-root "$root/exec" --bridge=none --storage-driver=vfs >"$root/daemon.log" 2>&1 &
for _ in {1..40}; do D info >/dev/null 2>&1 && break; sleep 1; done
D info >/dev/null 2>&1 || die daemon-start
pid="$(sudo cat "$root/dockerd.pid")"
[[ "$pid" =~ ^[0-9]+$ && "$(sudo readlink "/proc/$pid/ns/net")" == "$(N readlink /proc/self/ns/net)" && "$(sudo readlink "/proc/$pid/ns/net")" != "$(readlink /proc/self/ns/net)" ]] || die daemon-netns
# Enforce no default/direct route to documentation, metadata, or IPv6 destinations.
routes() {
  for addr in 192.0.2.53 198.51.100.7 169.254.169.254; do
    if N ip -4 route get "$addr" >/dev/null 2>&1; then die ipv4-route; fi
  done
  if N ip -6 route get 2001:db8::53 >/dev/null 2>&1; then die ipv6-route; fi
  [[ -z "$(N ip -4 route show default)" && -z "$(N ip -6 route show default)" ]] || die default-route
}
routes
echo QA_NET_PASS daemon-no-uplink
D load -i "$root/image.tar" >"$root/load.log" 2>&1 || die offline-load
[[ "$(D image inspect -f '{{.Id}}' pl-qa-probe:local)" == "$source_id" ]] || die image-mismatch
D network create --driver bridge --subnet 172.28.77.0/24 proofnet >/dev/null
D run -d --pull never --name target --network proofnet --cap-drop ALL --security-opt=no-new-privileges pl-qa-probe:local sh -ec 'mkdir -p /tmp/proof; echo local-proof > /tmp/proof/index.html; httpd -f -p 8080 -h /tmp/proof' >/dev/null
D run -d --pull never --name probe --network proofnet --dns 192.0.2.53 --cap-drop ALL --security-opt=no-new-privileges pl-qa-probe:local sleep 300 >/dev/null
[[ "$(D network inspect -f '{{.EnableIPv6}}' proofnet)" == false ]] || die ipv6-enabled
# Check the netns contains only loopback and daemon-created bridge/veth endpoints.
N ip -j link | jq -e 'all(.[]; .ifname=="lo" or (.ifname|test("^(br-|veth)[a-f0-9]+$")))' >/dev/null || die unexpected-link
routes
D exec probe grep -q '^nameserver 127.0.0.11$' /etc/resolv.conf || die embedded-dns-absent
[[ "$(D inspect -f '{{json .HostConfig.Dns}}' probe)" == '["192.0.2.53"]' ]] || die expected-upstream-not-recorded
D exec probe sh -ec 'command -v nslookup; command -v wget; command -v timeout' >/dev/null || die probe-applets
D exec probe nslookup target 127.0.0.11 >"$root/local-dns.log" 2>&1 || die local-dns
[[ "$(D exec probe wget -qO- -T 3 http://target:8080/)" == local-proof ]] || die local-http
echo QA_NET_PASS embedded-local-dns-http
# Tests use only reserved documentation and metadata addresses, never actual domains or endpoints.
negative() {
  local label="$1" rc=0; shift
  D exec probe "$@" >"$root/$label.log" 2>&1 || rc=$?
  # Explicitly exclude Docker invocation/command errors; expected failure or bounded timeout only.
  [[ "$rc" == 1 || "$rc" == 124 || "$rc" == 143 ]] || die "$label-unexpected-status"
  D exec probe true || die probe-no-longer-running
}
negative embedded-external-dns timeout 8 nslookup nonexisting.qa.invalid 127.0.0.11
negative direct-dns timeout 8 nslookup nonexisting.qa.invalid 192.0.2.53
negative direct-ipv4 wget -qO- -T 3 http://198.51.100.7/
negative metadata wget -qO- -T 3 http://169.254.169.254/
negative direct-ipv6 wget -qO- -T 3 'http://[2001:db8::53]/'
routes
echo QA_NET_PASS negative-dns-ipv4-ipv6-metadata
echo QA_NET_PASS proof-only-no-database
