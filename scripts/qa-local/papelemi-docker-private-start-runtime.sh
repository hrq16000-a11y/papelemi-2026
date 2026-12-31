#!/usr/bin/env bash
# Root inside disposable net + mount + PID namespaces. Startup only, no containers or images.
set -Eeuo pipefail
set +x
die(){ printf 'QA_R42A_FAIL %s\n' "$1" >&2;exit 1; }
pass(){ printf 'QA_R42A_PASS %s\n' "$1"; }
[[ "$#" == 4 && "$(id -u)" == 0 && "$$" == 1 && "$4" =~ ^/home/[A-Za-z0-9._-]+$ ]] || die invocation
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
private_mount /run r42a-run 0755
private_mount /tmp r42a-tmp 1777
private_mount /var/tmp r42a-var-tmp 1777
private_mount /dev/shm r42a-shm 1777
private_mount /root r42a-root 0700
private_mount "$4" r42a-runner-home 0700
for path in /var/lib/docker /var/lib/containerd;do
  if [[ -e "$path" ]];then private_mount "$path" "r42a-${path##*/}" 0700;fi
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
  printf 'QA_R42A_DIAG %s %s\n' "$tag" "$reason"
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
cd_pid="";dd_pid=""
cleanup(){
  local rc=$?
  set +e
  local pid bin
  for name in dd cd;do
    if [[ "$name" == dd ]];then pid="$dd_pid";bin="$dockerd_bin";else pid="$cd_pid";bin="$containerd_bin";fi
    if [[ -n "$pid" && -e /proc/$pid ]]; then
      if awk '$1=="State:" && $2=="Z" {found=1} END{exit !found}' "/proc/$pid/status";then wait "$pid" 2>/dev/null || true;continue;fi
      if ! private_pid "$pid" "$bin";then printf 'QA_R42A_FAIL cleanup-pid-unverified\n' >&2;exit 1;fi
      kill -TERM "$pid" 2>/dev/null
      for _ in {1..20};do kill -0 "$pid" 2>/dev/null || break;sleep .25;done
      if kill -0 "$pid" 2>/dev/null;then
        if awk '$1=="State:" && $2=="Z" {found=1} END{exit !found}' "/proc/$pid/status";then wait "$pid" 2>/dev/null || true;continue;fi
        if private_pid "$pid" "$bin";then kill -KILL "$pid" 2>/dev/null;else printf 'QA_R42A_FAIL cleanup-pid-drift\n' >&2;exit 1;fi
      fi
      wait "$pid" 2>/dev/null || true
    fi
  done
  routes
  [[ -z "$dd_pid" || ! -e /proc/$dd_pid ]] || { printf 'QA_R42A_FAIL cleanup-dockerd\n' >&2;exit 1; }
  [[ -z "$cd_pid" || ! -e /proc/$cd_pid ]] || { printf 'QA_R42A_FAIL cleanup-containerd\n' >&2;exit 1; }
  printf 'QA_R42A_PASS private-processes-stopped\n'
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
pass no-images-containers-db-or-uplink
