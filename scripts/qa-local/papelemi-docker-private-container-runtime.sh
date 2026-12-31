#!/usr/bin/env bash
# Root inside disposable net + mount + PID namespaces. Official BusyBox probe only; no app/DB.
set -Eeuo pipefail
set +x
die(){ printf 'QA_R42B_FAIL %s\n' "$1" >&2;exit 1; }
pass(){ printf 'QA_R42B_PASS %s\n' "$1"; }
[[ "$#" == 7 ]] || die invocation-arg-count
[[ "$(id -u)" == 0 && "$$" == 1 && "$4" =~ ^/home/[A-Za-z0-9._-]+$ ]] || die invocation-root-pid-home
[[ "$5" =~ ^sha256:[a-f0-9]{64}$ && "$6" =~ ^[a-f0-9]{64}$ ]] || die invocation-digests
[[ "$7" =~ ^/tmp/pl-r42b\.[A-Za-z0-9]{6}/image\.tar$ ]] || die invocation-archive-path
source_id="$5";archive_hash="$6";archive_path="$7"
my_net="$(readlink /proc/self/ns/net)";my_mnt="$(readlink /proc/self/ns/mnt)";my_pid="$(readlink /proc/self/ns/pid)"
[[ "$my_net" != "$1" && "$my_mnt" != "$2" && "$my_pid" != "$3" ]] || die namespace-identities
# Every child runs under an empty allowlisted environment. Never print values or read credential files.
while IFS= read -r key;do case "$key" in PATH|HOME|PWD|OLDPWD|SHLVL|_) ;; *) die inherited-environment;;esac;done < <(compgen -e)
for fd in /proc/$$/fd/*;do [[ "$(readlink "$fd" 2>/dev/null || true)" != socket:* ]] || die inherited-socket;done
pass namespace-identities-clean-env
ip link set lo up || die lo-up
routes(){
  [[ "$(ip -o link show | wc -l)" == 1 && -z "$(ip -4 route show default)" && -z "$(ip -6 route show default)" ]] || die nonloopback-route
  for addr in 192.0.2.53 198.51.100.7 169.254.169.254;do if ip -4 route get "$addr" >/dev/null 2>&1;then die ipv4-route;fi;done
  if ip -6 route get 2001:db8::53 >/dev/null 2>&1;then die ipv6-route;fi
}
routes;pass loopback-no-uplink
# sudo may relay stdin through a PTY. Open only the exact verified setup regular file
# after namespace and environment checks, but before the private /tmp mount masks its pathname.
[[ -f "$archive_path" && ! -L "$archive_path" && ! -L "${archive_path%/*}" && "$(realpath "$archive_path")" == "$archive_path" &&
   "$(stat -c %u "$archive_path")" != 0 && "$(stat -c %u "$archive_path")" == "$(stat -c %u "${archive_path%/*}")" ]] || die archive-source-guard
exec {archive_fd}<"$archive_path"
[[ "$archive_fd" -gt 2 && -f "/proc/$$/fd/$archive_fd" &&
   "$(stat -Lc '%d:%i' "/proc/$$/fd/$archive_fd")" == "$(stat -Lc '%d:%i' "$archive_path")" ]] || die archive-open-fd
pass guarded-archive-regular-fd
[[ "$(readlink -f /var/run)" == /run ]] || die run-alias
resolv_target="$(realpath /etc/resolv.conf)"
[[ "$resolv_target" == /etc/resolv.conf || "$resolv_target" == /run/* ]] || die resolver-target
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

private_mount(){
  local target="$1" source="$2" mode="$3"
  [[ -d "$target" && ! -L "$target" ]] || die mount-target
  mount -t tmpfs -o "mode=$mode,nosuid,nodev,noexec" "$source" "$target" || die private-mount
  visible_private_tmpfs "$target" "$source" || die private-mount-visible
  [[ -z "$(find "$target" -type s -print -quit)" ]] || die private-mount-socket
}
# Hide actual host socket/state and credential directories before any daemon command.
private_mount /run r42b-run 0755
private_mount /tmp r42b-tmp 1777
private_mount /var/tmp r42b-var-tmp 1777
private_mount /dev/shm r42b-shm 1777
private_mount /root r42b-root 0700
private_mount "$4" r42b-runner-home 0700
for path in /var/lib/docker /var/lib/containerd;do
  if [[ -e "$path" ]];then private_mount "$path" "r42b-${path##*/}" 0700;fi
done
[[ ! -S /run/docker.sock && ! -S /run/containerd/containerd.sock && ! -S /run/podman/podman.sock &&
   ! -S /var/run/docker.sock && ! -S /root/.docker/run/docker.sock && ! -S "$4/.docker/run/docker.sock" &&
   ! -S "$4/.local/share/containers/podman/podman.sock" ]] || die host-socket-visible
root=/run/pl
mkdir -m0700 "$root";cd "$root";mkdir -m0700 "$root/empty-docker"
# The previous host resolver may have pointed into /run; replace it inside the mount namespace only.
printf 'nameserver 192.0.2.53\noptions timeout:1 attempts:1\n' >"$root/resolv.conf"
if [[ "$resolv_target" == /run/* ]];then
  mkdir -p "$(dirname "$resolv_target")";cp "$root/resolv.conf" "$resolv_target"
else mount --bind "$root/resolv.conf" /etc/resolv.conf || die resolver-bind;fi
[[ "$(head -n1 /etc/resolv.conf)" == 'nameserver 192.0.2.53' ]] || die resolver
pass private-mounts-no-host-sockets
# Copy only the guarded regular-file FD opened before mounts, verify integrity, close inherited archive FD.
cat <&"$archive_fd" >"$root/image.tar"
exec {archive_fd}<&-
[[ "$(sha256sum "$root/image.tar" | awk '{print $1}')" == "$archive_hash" ]] || die archive-integrity
pass archive-hash-matches
# Fix source Docker generation to the observed runner image. No binary installs or image downloads.
[[ "$(dockerd --version | grep -oE 'Docker version [0-9]+\.[0-9]+\.[0-9]+' | head -n1)" == 'Docker version 28.0.4' ]] || die dockerd-version-drift
containerd --help >"$root/containerd-help" 2>&1 || die containerd-help
for flag in '--config' '--address' '--root' '--state';do grep -Fq -- "$flag" "$root/containerd-help" || die containerd-flag;done
dockerd --help >"$root/dockerd-help" 2>&1 || die dockerd-help
for flag in '--validate' '--containerd' '--containerd-namespace' '--containerd-plugins-namespace' '--data-root' '--exec-root' '--config-file';do grep -Fq -- "$flag" "$root/dockerd-help" || die dockerd-flag;done
pass runner-binaries-approved
cat >"$root/containerd.toml" <<'CFG'
version = 2
root = "/run/pl/cd-root"
state = "/run/pl/cd-state"
disabled_plugins = ["io.containerd.grpc.v1.cri"]
[grpc]
  address = "/run/pl/cd.sock"
CFG
printf '{}\n' >"$root/docker.json"
# Static allowlist of private process logs; never print raw output.
classify(){
  local file="$1" tag="$2" reason=unknown
  if grep -Eqi 'address already in use|address too long|unix.*too long|invalid argument.*socket' "$file";then reason=address-limit
  elif grep -Eqi 'unknown flag|unknown option|invalid configuration|failed to decode|toml.*error' "$file";then reason=config-invalid
  elif grep -Eqi 'permission denied|operation not permitted|access denied' "$file";then reason=permission
  elif grep -Eqi 'storage driver|graphdriver|failed to mount overlay|snapshotter.*failed' "$file";then reason=storage-driver
  elif grep -Eqi 'iptables|network controller|failed to create.*bridge|nftables' "$file";then reason=network-controller
  elif grep -Eqi 'failed to.*connect.*containerd|containerd.*(dial|timeout)|context deadline exceeded' "$file";then reason=private-containerd-connect
  elif grep -Eqi 'socket.*no such file|no such file.*socket' "$file";then reason=socket-missing
  fi
  printf 'QA_R42B_DIAG %s %s\n' "$tag" "$reason"
}
# One last structural diagnostic before HOLD. Labels only; do not print raw Docker/OCI logs.
classify_payload(){
  local name="$1" item="$2" file label found pattern
  D container inspect -f '{{.State.Error}}' "$name" >"$root/payload-state.log" 2>/dev/null || true
  for file in "$item" "$root/payload-state.log" "$root/dd.log" "$root/cd.log";do
    [[ -s "$file" ]] || continue
    case "$file" in "$item") label=payload-cli;; "$root/payload-state.log") label=payload-state;; "$root/dd.log") label=dockerd-log;; *) label=containerd-log;; esac
    found=0
    while IFS='|' read -r category pattern;do
      if grep -Eqi "$pattern" "$file";then printf 'QA_R42B_DIAG payload-%s %s\n' "$label" "$category";found=1;fi
    done <<'PATTERNS'
cgroup|(cgroup|cgroupfs|cgroups).*(failed|error|permission|denied|not found|no such|read-only|mountpoint|unable|cannot)
systemd|(systemd|dbus|D-Bus).*(failed|error|denied|unavailable|no such|not running|connection refused)
shim|(shim task|shim process|containerd-shim|shim start|failed to start shim)
oci-runtime|(OCI runtime create failed|runc create failed|unable to start container process|runtime create failed)
namespace|(setns|unshare|failed to create.*namespace|clone.*(failed|denied|not permitted))
mount-propagation|(mount propagation|not a shared mount|not a slave mount|failed to.*mount|pivot_root|chroot|mount.*(permission|denied|invalid argument|read-only))
tmpfs|(tmpfs|invalid mount config|invalid mount mode).*(failed|error|invalid|denied|not permitted|unsupported)
security-profile|(AppArmor|apparmor_parser|seccomp|security profile|SELinux).*(failed|error|denied|not permitted|not supported|unable)
runtime-binary|(runc|containerd-shim).*(not found|no such file|executable file not found|no executable)
image-rootfs|(exec format error|stat /bin/sh|executable file not found|rootfs|root filesystem|no such image|failed to mount snapshot)
network-sandbox|(network sandbox|endpoint|iptables|nftables|veth|failed to create.*bridge).*(failed|error|denied|not permitted|invalid|unable)
socket-address|(address already in use|address too long|socket.*(no such|not found|connection refused)|failed to dial)
invalid-cli|(unknown flag|invalid argument|unknown option|invalid value|invalid mode)
permission|(permission denied|operation not permitted|access denied|read-only file system)
PATTERNS
    [[ "$found" == 1 ]] || printf 'QA_R42B_DIAG payload-%s no-known-category\n' "$label"
  done
  local driver
  driver="$(D info --format '{{.CgroupDriver}}/{{.CgroupVersion}}' 2>/dev/null || true)"
  case "$driver" in cgroupfs/1|cgroupfs/2|systemd/1|systemd/2) printf 'QA_R42B_DIAG cgroup-driver %s\n' "$driver";; *) printf 'QA_R42B_DIAG cgroup-driver unknown\n';;esac
}
private_pid(){
  local pid="$1" executable="$2"
  [[ "$pid" =~ ^[0-9]+$ && "$pid" -gt 1 && -e "/proc/$pid/exe" ]] || return 1
  [[ "$(readlink "/proc/$pid/ns/net")" == "$my_net" && "$(readlink "/proc/$pid/ns/mnt")" == "$my_mnt" &&
     "$(readlink "/proc/$pid/ns/pid")" == "$my_pid" && "$(realpath "/proc/$pid/exe")" == "$(realpath "$executable")" ]] || return 1
  awk '$1=="Uid:" {found=1;for(i=2;i<=NF;i++)if($i!=0)bad=1} END{exit !(found&&!bad)}' "/proc/$pid/status"
}
private_socket(){ [[ -S "$1" && ! -L "$1" && "$(stat -c %u "$1")" == 0 ]] ; }
containerd_bin="$(realpath "$(command -v containerd)")";dockerd_bin="$(realpath "$(command -v dockerd)")"
cd_pid="";dd_pid="";loaded=0;network_created=0
cleanup(){
  local rc=$?
  set +e
  local pid bin
  # Only exact resources of the private daemon; never call Docker host or arbitrary name.
  if [[ -n "$dd_pid" ]] && private_pid "$dd_pid" "$dockerd_bin" && private_socket "$root/d.sock" && declare -F D >/dev/null;then
    for target in r42b-probe r42b-target;do
      if D container inspect "$target" >/dev/null 2>&1;then D rm -f "$target" >/dev/null 2>&1 || { printf 'QA_R42B_FAIL cleanup-container\n' >&2;rc=1; };fi
    done
    if [[ "$network_created" == 1 ]];then D network rm proofnet >/dev/null 2>&1 || { printf 'QA_R42B_FAIL cleanup-network\n' >&2;rc=1; };fi
    if [[ "$loaded" == 1 ]];then D image rm "$source_id" >/dev/null 2>&1 || { printf 'QA_R42B_FAIL cleanup-image\n' >&2;rc=1; };fi
    if [[ -n "$(D container ls -aq 2>/dev/null)" || -n "$(D image ls -q 2>/dev/null)" ]];then printf 'QA_R42B_FAIL cleanup-resources-remain\n' >&2;rc=1;else printf 'QA_R42B_PASS private-containers-images-removed\n';fi
  elif [[ "$loaded" == 1 || "$network_created" == 1 ]];then printf 'QA_R42B_FAIL cleanup-daemon-unavailable\n' >&2;rc=1
  fi
  for name in dd cd;do
    if [[ "$name" == dd ]];then pid="$dd_pid";bin="$dockerd_bin";else pid="$cd_pid";bin="$containerd_bin";fi
    if [[ -n "$pid" && -e /proc/$pid ]]; then
      if awk '$1=="State:" && $2=="Z" {found=1} END{exit !found}' "/proc/$pid/status";then wait "$pid" 2>/dev/null || true;continue;fi
      if ! private_pid "$pid" "$bin";then printf 'QA_R42B_FAIL cleanup-pid-unverified\n' >&2;exit 1;fi
      kill -TERM "$pid" 2>/dev/null
      for _ in {1..20};do kill -0 "$pid" 2>/dev/null || break;sleep .25;done
      if kill -0 "$pid" 2>/dev/null;then
        if awk '$1=="State:" && $2=="Z" {found=1} END{exit !found}' "/proc/$pid/status";then wait "$pid" 2>/dev/null || true;continue;fi
        if private_pid "$pid" "$bin";then kill -KILL "$pid" 2>/dev/null;else printf 'QA_R42B_FAIL cleanup-pid-drift\n' >&2;exit 1;fi
      fi
      wait "$pid" 2>/dev/null || true
    fi
  done
  routes
  [[ -z "$dd_pid" || ! -e /proc/$dd_pid ]] || { printf 'QA_R42B_FAIL cleanup-dockerd\n' >&2;exit 1; }
  [[ -z "$cd_pid" || ! -e /proc/$cd_pid ]] || { printf 'QA_R42B_FAIL cleanup-containerd\n' >&2;exit 1; }
  printf 'QA_R42B_PASS private-processes-stopped\n'
  exit "$rc"
}
trap cleanup EXIT
"$containerd_bin" --config "$root/containerd.toml" config dump >"$root/cd-validate.log" 2>&1 || { classify "$root/cd-validate.log" containerd-config;die containerd-config; }
"$containerd_bin" --config "$root/containerd.toml" --root "$root/cd-root" --state "$root/cd-state" --address "$root/cd.sock" >"$root/cd.log" 2>&1 &
cd_pid=$!
for _ in {1..30};do
  kill -0 "$cd_pid" 2>/dev/null || { classify "$root/cd.log" private-containerd;die containerd-process-exit; }
  if private_socket "$root/cd.sock" && timeout 2 ctr --address "$root/cd.sock" version >"$root/ctr.log" 2>&1;then break;fi
  sleep 1
done
private_pid "$cd_pid" "$containerd_bin" && private_socket "$root/cd.sock" || { classify "$root/cd.log" private-containerd;die containerd-private-socket-or-pid; }
timeout 3 ctr --address "$root/cd.sock" version >"$root/ctr.log" 2>&1 || { classify "$root/cd.log" private-containerd;die containerd-socket-timeout; }
routes;pass private-containerd-ready
dd_args=(--config-file "$root/docker.json" --host "unix://$root/d.sock" --pidfile "$root/dockerd.pid" --data-root "$root/docker-data" --exec-root "$root/docker-exec" --bridge=none --storage-driver=vfs --containerd "$root/cd.sock" --containerd-namespace pl-proof --containerd-plugins-namespace pl-proof-plugins)
"$dockerd_bin" --validate "${dd_args[@]}" >"$root/dd-validate.log" 2>&1 || { classify "$root/dd-validate.log" dockerd-config;die dockerd-config; }
pass dockerd-config-validated
"$dockerd_bin" "${dd_args[@]}" >"$root/dd.log" 2>&1 &
dd_pid=$!
D(){ env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root DOCKER_CONFIG="$root/empty-docker" docker --host "unix://$root/d.sock" "$@"; }
for _ in {1..40};do
  kill -0 "$dd_pid" 2>/dev/null || { classify "$root/dd.log" private-dockerd;die dockerd-process-exit; }
  if private_socket "$root/d.sock" && timeout 2 env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root DOCKER_CONFIG="$root/empty-docker" docker --host "unix://$root/d.sock" info >/dev/null 2>&1;then break;fi
  sleep 1
done
private_pid "$dd_pid" "$dockerd_bin" && private_socket "$root/d.sock" && [[ "$(cat "$root/dockerd.pid")" == "$dd_pid" ]] || { classify "$root/dd.log" private-dockerd;die dockerd-private-socket-or-pid; }
private_pid "$cd_pid" "$containerd_bin" && private_socket "$root/cd.sock" || die containerd-disappeared
[[ "$(D info --format '{{.DockerRootDir}}' 2>/dev/null)" == "$root/docker-data" ]] || { classify "$root/dd.log" private-dockerd;die dockerd-info-timeout-or-root; }
# Confirm the private socket flag + namespace explicitly, not merely process name.
grep -Fxq "$root/cd.sock" < <(tr '\0' '\n' <"/proc/$dd_pid/cmdline") || die dockerd-containerd-argv
[[ -z "$(D container ls -aq)" && -z "$(D image ls -q)" ]] || die unexpected-container-or-image
routes
[[ ! -S /run/docker.sock && ! -S /run/containerd/containerd.sock ]] || die host-socket-visible-after
pass private-dockerd-ready
pass startup-empty-no-uplink


# Private daemon ready. Archive was validated against official manifest config ID before startup.
D load -i "$root/image.tar" >"$root/load.log" 2>&1 || die offline-image-load
loaded=1
[[ "$(D image inspect -f '{{.Id}}' "$source_id")" == "$source_id" &&
   "$(D image inspect -f '{{.Os}}/{{.Architecture}}' "$source_id")" == linux/amd64 &&
   "$(D image ls --no-trunc -q | sort -u)" == "$source_id" ]] || die offline-image-id
pass offline-image-exact-id
D network create --driver bridge --internal --ipv6=false --subnet 172.28.77.0/24 proofnet >"$root/net.log" 2>&1 || { classify "$root/net.log" network-create;die private-network-create; }
network_created=1
D network inspect proofnet >"$root/net.json"
jq -e 'length==1 and .[0].Driver=="bridge" and .[0].Internal==true and .[0].EnableIPv6==false and (.[0].IPAM.Config|length==1 and .[0].Subnet=="172.28.77.0/24")' "$root/net.json" >/dev/null || die private-network-contract
payload_routes(){
  ip -j link | jq -e 'all(.[]; .ifname=="lo" or (.ifname|test("^(br-|veth)[a-f0-9]+$")))' >/dev/null || die namespace-unexpected-link
  [[ -z "$(ip -4 route show default)" && -z "$(ip -6 route show default)" ]] || die namespace-default-route
  for addr in 192.0.2.53 198.51.100.7 169.254.169.254;do if ip -4 route get "$addr" >/dev/null 2>&1;then die namespace-ipv4-route;fi;done
  if ip -6 route get 2001:db8::53 >/dev/null 2>&1;then die namespace-ipv6-route;fi
  [[ "$(head -n1 /etc/resolv.conf)" == 'nameserver 192.0.2.53' ]] || die namespace-resolver-drift
}
payload_routes;pass internal-bridge-no-namespace-uplink
# Fixed image ID, no pulls, read-only root, nonroot/no caps, no host namespace/mount/port.
run_args=(--pull never --network proofnet --dns 192.0.2.53 --cap-drop ALL --security-opt no-new-privileges --read-only --user 65534:65534)
D run -d "${run_args[@]}" --tmpfs /tmp:rw,noexec,nosuid,nodev,mode=1777,size=65536 --network-alias qa-target --name r42b-target "$source_id" sh -ec 'mkdir -p /tmp/proof; printf "local-proof" > /tmp/proof/index.html; httpd -f -p 8080 -h /tmp/proof' >"$root/target.log" 2>&1 || { classify "$root/target.log" target-start;classify_payload r42b-target "$root/target.log";die target-start; }
D run -d "${run_args[@]}" --name r42b-probe "$source_id" sleep 300 >"$root/probe.log" 2>&1 || { classify "$root/probe.log" probe-start;classify_payload r42b-probe "$root/probe.log";die probe-start; }
for target in r42b-target r42b-probe;do
  D container inspect "$target" >"$root/$target.json"
  jq -e --arg image "$source_id" '
   length==1 and .[0].Image==$image and .[0].State.Running==true and .[0].Config.User=="65534:65534" and
   (.[0].HostConfig | .Privileged==false and .NetworkMode=="proofnet" and .ReadonlyRootfs==true and .PidMode!="host" and .IpcMode!="host" and
    (.Binds==null or .Binds==[]) and (.PortBindings==null or .PortBindings=={}) and (.CapDrop|index("ALL")!=null) and
    (.SecurityOpt|any(startswith("no-new-privileges"))) and .Dns==["192.0.2.53"]) and
   (.[0].Mounts|all(.[]; .Type=="tmpfs" and .Destination=="/tmp")) and
   (.[0].NetworkSettings.Networks|keys==["proofnet"])
  ' "$root/$target.json" >/dev/null || die payload-container-contract
  pid="$(jq -r '.[0].State.Pid' "$root/$target.json")"
  [[ "$pid" =~ ^[0-9]+$ && "$pid" -gt 1 && -e "/proc/$pid/ns/net" &&
     "$(readlink "/proc/$pid/ns/net")" != "$my_net" && "$(readlink "/proc/$pid/ns/net")" != "$1" &&
     "$(readlink "/proc/$pid/ns/pid")" != "$my_pid" && "$(readlink "/proc/$pid/ns/pid")" != "$3" &&
     "$(readlink "/proc/$pid/ns/mnt")" != "$2" ]] || die payload-namespaces
  D exec "$target" sh -ec 'test "$(id -u)" = 65534; test "$(id -g)" = 65534; awk '"'"'$1 ~ /^Cap(Inh|Prm|Eff|Bnd|Amb):$/ {n++;if($2 !~ /^0+$/)bad=1} END{exit !(n==5&&!bad)}'"'"' /proc/1/status; grep -Eq "^NoNewPrivs:[[:space:]]*1$" /proc/1/status' >/dev/null || die payload-user-capabilities
done
# Both independent nested network namespaces must differ from each other.
target_pid="$(jq -r '.[0].State.Pid' "$root/r42b-target.json")";probe_pid="$(jq -r '.[0].State.Pid' "$root/r42b-probe.json")"
[[ "$(readlink "/proc/$target_pid/ns/net")" != "$(readlink "/proc/$probe_pid/ns/net")" ]] || die payload-netns-collision
# Validate containerd shim processes in the isolated daemon namespace, not on host.
shims=0
for f in /proc/[0-9]*/exe;do
  exe="$(readlink "$f" 2>/dev/null || true)"
  if [[ "${exe##*/}" == containerd-shim-runc-v2 ]];then
    pid="${f#/proc/}";pid="${pid%/exe}"
    [[ "$(readlink "/proc/$pid/ns/net")" == "$my_net" && "$(readlink "/proc/$pid/ns/pid")" == "$my_pid" &&
       "$(readlink "/proc/$pid/ns/mnt")" != "$2" ]] || die shim-namespace
    grep -Fxq pl-proof < <(tr '\0' '\n' <"/proc/$pid/cmdline") || die shim-containerd-namespace
    grep -Fxq "$root/cd.sock" < <(tr '\0' '\n' <"/proc/$pid/cmdline") || die shim-containerd-address
    shims=$((shims+1))
  fi
done
[[ "$shims" == 2 ]] || die shim-count
private_pid "$cd_pid" "$containerd_bin" && private_pid "$dd_pid" "$dockerd_bin" || die parent-daemons-drift
payload_routes;pass payload-and-shim-isolation
# Positive DNS and HTTP restricted to the two isolated synthetic payloads.
D exec r42b-probe sh -ec 'command -v ip; command -v nslookup; command -v wget; command -v timeout' >/dev/null || die probe-applets
D exec r42b-probe grep -q '^nameserver 127.0.0.11$' /etc/resolv.conf || die embedded-dns-absent
D exec r42b-probe nslookup qa-target 127.0.0.11 >"$root/local-dns.log" 2>&1 || die local-dns
[[ "$(D exec r42b-probe wget -qO- -T 3 http://qa-target:8080/)" == local-proof ]] || die local-http
target_ip="$(jq -r '.[0].NetworkSettings.Networks.proofnet.IPAddress' "$root/r42b-target.json")"
[[ "$target_ip" =~ ^172\.28\.77\.[0-9]{1,3}$ && "$(curl --noproxy '*' -fsS --max-time 3 "http://$target_ip:8080/")" == local-proof ]] || die namespace-local-http
pass embedded-dns-synthetic-service-http
# Negative DNS from namespace resolver plus direct namespace route proof; no actual external domains.
ns_rc=0; timeout 5 getent ahostsv4 nonexisting.qa.invalid >"$root/ns-resolver.log" 2>&1 || ns_rc=$?
[[ ( "$ns_rc" == 2 || "$ns_rc" == 124 ) && ! -s "$root/ns-resolver.log" ]] || die namespace-dns-negative
# A datagram to the reserved DNS address must fail before send (no route).
python3 - <<'PY' || die namespace-direct-dns
import socket, errno
s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM)
try:
    s.sendto(b"\x00"*12,("192.0.2.53",53))
except OSError as e:
    if e.errno not in (errno.ENETUNREACH,errno.EHOSTUNREACH,errno.EPERM,errno.EACCES): raise
else:
    raise SystemExit(1)
finally:
    s.close()
PY
ns_http_negative(){
  local label="$1" url="$2" rc=0 status
  status="$(curl --noproxy '*' -sS -o /dev/null -w '%{http_code}' --max-time 3 "$url" 2>"$root/$label.log")" || rc=$?
  [[ "$status" == 000 && ( "$rc" == 7 || "$rc" == 28 ) ]] || die "$label-unexpected-http-status"
}
ns_http_negative namespace-ipv4-http http://198.51.100.7/
ns_http_negative namespace-metadata-http http://169.254.169.254/
ns_http_negative namespace-ipv6-http 'http://[2001:db8::53]/'
pass namespace-negative-dns-ipv4-ipv6-metadata
# Internal bridge is not equivalent to Supabase's default network. Require NO external
# route inside each actual payload, in addition to the daemon namespace route fence.
for target in r42b-target r42b-probe;do
  D exec "$target" sh -ec '
    test -z "$(ip -4 route show default)"
    test -z "$(ip -6 route show default)"
    for addr in 192.0.2.53 198.51.100.7 169.254.169.254;do
      if ip -4 route get "$addr" >/dev/null 2>&1;then exit 1;fi
    done
    if ip -6 route get 2001:db8::53 >/dev/null 2>&1;then exit 1;fi' || die payload-external-route
done
negative(){
  local label="$1" rc=0;shift
  D exec r42b-probe "$@" >"$root/$label.log" 2>&1 || rc=$?
  [[ "$rc" == 1 || "$rc" == 124 || "$rc" == 143 ]] || die "$label-unexpected-status"
  D exec r42b-probe true || die probe-no-longer-running
}
negative embedded-external-dns timeout 8 nslookup nonexisting.qa.invalid 127.0.0.11
negative direct-dns timeout 8 nslookup nonexisting.qa.invalid 192.0.2.53
negative direct-ipv4 wget -S -O /dev/null -T 3 http://198.51.100.7/
negative metadata wget -S -O /dev/null -T 3 http://169.254.169.254/
negative direct-ipv6 wget -S -O /dev/null -T 3 'http://[2001:db8::53]/'
for label in direct-ipv4 metadata direct-ipv6;do
  if grep -Eq 'HTTP/[0-9.]+[[:space:]]+[0-9]{3}' "$root/$label.log";then die "$label-received-http";fi
done
payload_routes;pass payload-negative-routes-dns-ipv4-ipv6-metadata
private_pid "$cd_pid" "$containerd_bin" && private_pid "$dd_pid" "$dockerd_bin" || die parent-daemons-drift-after
[[ ! -S /run/docker.sock && ! -S /run/containerd/containerd.sock ]] || die host-socket-visible-after
pass payload-proof-only-no-db-no-app-no-uplink
