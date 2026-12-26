#!/usr/bin/env bash
# Draft, manual opt-in only: disposable Ubuntu GitHub-hosted runner. No workflow hook.
set -Eeuo pipefail
set +x
die() { printf 'PapeLemi QA preflight: %s\n' "$1" >&2; exit 1; }
# BLOCKED: Docker embedded DNS can be forwarded by the host daemon. Do not execute this draft
# until an independent negative DNS egress proof and reviewed runner design exist.
die "PostgREST mode disabled pending Docker embedded DNS egress proof; use synthetic transport draft instead"
[[ "${PAPELEMI_RUN_LOCAL_SSR_QA:-}" == 1 && "${GITHUB_ACTIONS:-}" == true && "${RUNNER_OS:-}" == Linux && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]] || die "requires explicit opt-in on a GitHub-hosted Linux runner"
[[ "$(id -u)" != 0 && -n "${PAPELEMI_QA_EXPECT_SHA:-}" ]] || die "must be unprivileged and pin reviewed SHA"
[[ "$PAPELEMI_QA_EXPECT_SHA" =~ ^[a-f0-9]{40}$ && "$(git rev-parse HEAD)" == "$PAPELEMI_QA_EXPECT_SHA" ]] || die "checkout SHA mismatch"
[[ -z "$(git status --porcelain --untracked-files=no)" ]] || die "tracked worktree not clean"
for c in git tar bun node supabase docker ip curl sudo unshare runuser timeout setsid iptables ip6tables; do command -v "$c" >/dev/null || die "missing prerequisite $c"; done
[[ "$(env -i PATH="$PATH" HOME="$HOME" bun --version)" == 1.3.14 && "$(env -i PATH="$PATH" HOME="$HOME" supabase --version)" == 3.4.0 ]] || die "tool version drift"
node -e 'if(Number(process.versions.node.split(".")[0])<22)process.exit(1)' || die "Node 22+ required"
sudo -n true || die "noninteractive sudo unavailable"
sudo iptables -S DOCKER-USER >/dev/null || die "Docker forwarding chain absent"
sudo iptables -C FORWARD -j DOCKER-USER || die "Docker forwarding chain not reached"
[[ -z "$(docker ps -q)" ]] || die "runner not disposable: Docker containers already active"
[[ "$(docker network ls --filter driver=bridge --format '{{.Name}}')" == bridge ]] || die "unexpected Docker bridges before setup"

root="$(mktemp -d /tmp/papelemi-start-qa.XXXXXX)"
repo="$root/repo"; mkdir -p "$repo" "$root/home" "$root/pw"
project="papelemi-start-qa-$(printf '%s' "${root##*.}" | tr '[:upper:]' '[:lower:]')"
runner="$(id -un)"
node_bin="$(command -v node)"
qa_path="$PATH"
sock="$root/gate.sock"; ledger="$root/ledger.jsonl"; result="$root/result.json"
if [[ -z "$root" || "$root" != /tmp/papelemi-start-qa.* ]]; then die "temp guard"; fi
fwd="PLQA_FWD_$$"; in="PLQA_IN_$$"; fwd6="PLQA_F6_$$"; in6="PLQA_I6_$$"
stack=0; fence=0; gate_pid=""; sink_pid=""
clean() {
  local prior=$? cleanup_ok=1
  set +e
  [[ -z "$gate_pid" ]] || kill "$gate_pid" 2>/dev/null
  [[ -z "$sink_pid" ]] || kill "$sink_pid" 2>/dev/null
  if [[ "$stack" == 1 ]]; then
    (cd "$repo" && env -i PATH="$qa_path" HOME="$root/home" supabase stop --no-backup >/dev/null 2>&1)
    # Never remove network guards while any disposable container remains running.
    local remaining
    remaining="$(docker ps --format '{{.Names}}' 2>/dev/null)" || cleanup_ok=0
    if [[ ! -z "$remaining" ]]; then cleanup_ok=0; fi
  fi
  if [[ "$fence" == 1 && "$cleanup_ok" == 1 ]]; then
    sudo iptables -D DOCKER-USER -j "$fwd" 2>/dev/null
    sudo iptables -D INPUT -j "$in" 2>/dev/null
    sudo ip6tables -D FORWARD -j "$fwd6" 2>/dev/null
    sudo ip6tables -D INPUT -j "$in6" 2>/dev/null
    for chain in "$fwd" "$in"; do sudo iptables -F "$chain" 2>/dev/null; sudo iptables -X "$chain" 2>/dev/null; done
    for chain in "$fwd6" "$in6"; do sudo ip6tables -F "$chain" 2>/dev/null; sudo ip6tables -X "$chain" 2>/dev/null; done
  fi
  rm -rf -- "$root"
  if [[ "$cleanup_ok" != 1 ]]; then echo "QA cleanup could not prove containers stopped; retaining firewall until disposal" >&2; exit 1; fi
  exit "$prior"
}
trap clean EXIT
git archive "$PAPELEMI_QA_EXPECT_SHA" | tar -x -C "$repo"
cd "$repo"
[[ -z "$(find . \( -name '.env' -o -name '.env.*' -o -path './supabase/.temp' \) -print)" ]] || die "unexpected dotenv or linked metadata"
# No repo/production env or credentials are inherited by install, build or Supabase.
# Registry/browser/image downloads happen in setup, not in the app runtime.
env -i PATH="$qa_path" HOME="$root/home" CI=true bun install --frozen-lockfile >"$root/deps.log" 2>&1 || die "locked dependencies failed"
node -e 'if(require("@playwright/test/package.json").version!=="1.59.0")process.exit(1)' || die "Playwright version drift"
env -i PATH="$qa_path" HOME="$root/home" CI=true PLAYWRIGHT_BROWSERS_PATH="$root/pw" bunx playwright install --with-deps chromium >"$root/browser-install.log" 2>&1 || die "browser setup failed"
supabase start --help >"$root/supabase-start-help.txt"
grep -q -- '--exclude' "$root/supabase-start-help.txt" || die "installed CLI does not confirm --exclude support"
# Rewrite only the disposable config's project_id. Source tree/migrations unmodified.
grep -q '^project_id = "' supabase/config.toml || die "unrecognized config"
sed -i "s/^project_id = .*/project_id = \"$project\"/" supabase/config.toml
[[ "$(grep -c "^project_id = \"$project\"$" supabase/config.toml)" == 1 ]] || die "temp project ID failed"

# Based on reviewed Emporio #9: install guards BEFORE starting containers. Unique chains, no global policy changes.
for spec in "iptables $fwd" "iptables $in" "ip6tables $fwd6" "ip6tables $in6"; do
  read -r bin chain <<<"$spec"
  if sudo "$bin" -S "$chain" >/dev/null 2>&1; then die "unexpected existing QA firewall chain"; fi
done
fence=1
sudo iptables -N "$fwd"; sudo iptables -N "$in"
sudo ip6tables -N "$fwd6"; sudo ip6tables -N "$in6"
for binary in iptables ip6tables; do
  if [[ "$binary" == iptables ]]; then a="$fwd"; b="$in"; else a="$fwd6"; b="$in6"; fi
  sudo "$binary" -A "$a" -i br+ ! -o br+ -j REJECT
  sudo "$binary" -A "$a" -i docker0 ! -o docker0 -j REJECT
  sudo "$binary" -A "$a" ! -i br+ -o br+ -m conntrack --ctstate NEW -j REJECT
  sudo "$binary" -A "$a" ! -i docker0 -o docker0 -m conntrack --ctstate NEW -j REJECT
  sudo "$binary" -A "$b" -i br+ -m conntrack --ctstate NEW -j REJECT
  sudo "$binary" -A "$b" -i docker0 -m conntrack --ctstate NEW -j REJECT
done
sudo iptables -I DOCKER-USER 1 -j "$fwd"; sudo iptables -I INPUT 1 -j "$in"
sudo ip6tables -I FORWARD 1 -j "$fwd6"; sudo ip6tables -I INPUT 1 -j "$in6"
verify_fence() {
  [[ "$(sudo iptables -S FORWARD | grep '^-A ' | head -n 1)" == "-A FORWARD -j DOCKER-USER" ]] || die "Docker forwarding jump not first"
  for spec in "iptables DOCKER-USER $fwd" "iptables INPUT $in" "ip6tables FORWARD $fwd6" "ip6tables INPUT $in6"; do
    read -r bin parent target <<<"$spec"
    [[ "$(sudo "$bin" -S "$parent" | grep '^-A ' | head -n 1)" == "-A $parent -j $target" ]] || die "unexpected first firewall rule"
  done
  for spec in "iptables $fwd $in" "ip6tables $fwd6 $in6"; do
    read -r bin a b <<<"$spec"
    sudo "$bin" -C "$a" -i br+ ! -o br+ -j REJECT
    sudo "$bin" -C "$a" -i docker0 ! -o docker0 -j REJECT
    sudo "$bin" -C "$a" ! -i br+ -o br+ -m conntrack --ctstate NEW -j REJECT
    sudo "$bin" -C "$a" ! -i docker0 -o docker0 -m conntrack --ctstate NEW -j REJECT
    sudo "$bin" -C "$b" -i br+ -m conntrack --ctstate NEW -j REJECT
    sudo "$bin" -C "$b" -i docker0 -m conntrack --ctstate NEW -j REJECT
  done
}
verify_fence
stack=1
env -i PATH="$qa_path" HOME="$root/home" supabase start -x edge-runtime >"$root/start.log" 2>&1 || die "disposable stack start failed"
verify_fence
# Verify only the expected project network exists, and every running container belongs to it.
mapfile -t bridges < <(docker network ls --filter driver=bridge --format '{{.Name}}' | grep -vx bridge)
[[ "${#bridges[@]}" == 1 && "${bridges[0]}" == *"$project"* ]] || die "unexpected runtime bridge"
network="${bridges[0]}"
[[ -n "$(docker ps --format '{{.Names}}')" && -z "$(docker ps --format '{{.Names}}' | grep -v -- "$project" || true)" ]] || die "unexpected running container"
db="supabase_db_$project"
docker inspect "$db" >/dev/null || die "database container not found"
net_id="$(docker network inspect -f '{{.Id}}' "$network")"
gateway="$(docker network inspect -f '{{(index .IPAM.Config 0).Gateway}}' "$network")"
[[ "$gateway" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "unexpected Docker gateway"
[[ "$(docker network inspect -f '{{.EnableIPv6}}' "$network")" == false ]] || die "IPv6 Docker network not explicitly disabled"
ip link show "br-${net_id:0:12}" >/dev/null || die "bridge interface cannot be proved"
# Positive/negative local probe. The host sink is reachable on the host but must be rejected from the DB container.
"$node_bin" -e 'const http=require("node:http"); http.createServer((q,r)=>r.end("local-only-probe")).listen(0,process.argv[1],function(){require("node:fs").writeFileSync(process.argv[2],String(this.address().port));});' "$gateway" "$root/sink-port" >/dev/null 2>&1 &
sink_pid=$!
for _ in {1..20}; do [[ -s "$root/sink-port" ]] && break; sleep .2; done
[[ -s "$root/sink-port" ]] || die "local negative-probe sink unavailable"
sink_port="$(cat "$root/sink-port")"; [[ "$sink_port" =~ ^[0-9]+$ ]] || die "invalid probe port"
[[ "$(curl --noproxy '*' -fsS --max-time 2 "http://$gateway:$sink_port/")" == local-only-probe ]] || die "host probe control failed"
docker exec "$db" bash -c 'command -v timeout >/dev/null && timeout 3 bash -c "</dev/tcp/127.0.0.1/5432"' >/dev/null 2>&1 || die "DB probe positive control failed"
if docker exec "$db" bash -c 'timeout 3 bash -c "</dev/tcp/$1/$2"' _ "$gateway" "$sink_port" >/dev/null 2>&1; then die "container reached forbidden host sink"; fi
# Must see the reject counter increment, not just a connection timeout.
sudo iptables -L "$in" -v -n -x | awk '$3=="REJECT" && $1>0 {ok=1} END {exit !ok}' || die "host-input reject not observed"
kill "$sink_pid"; wait "$sink_pid" 2>/dev/null || true; sink_pid=""
verify_fence
env -i PATH="$qa_path" HOME="$root/home" supabase db reset --local --no-seed --yes >"$root/replay.log" 2>&1 || die "local replay failed"
env -i PATH="$qa_path" HOME="$root/home" supabase test db >"$root/db-test.log" 2>&1 || die "local DB contracts failed"
[[ "$(docker network inspect -f '{{.Id}}' "$network")" == "$net_id" ]] || die "local replay changed guarded network"
[[ "$(docker network inspect -f '{{.EnableIPv6}}' "$network")" == false ]] || die "local replay enabled IPv6"
[[ -z "$(docker ps --format '{{.Names}}' | grep -v -- "$project" || true)" ]] || die "local replay started an unexpected container"
verify_fence
local_status="$(env -i PATH="$qa_path" HOME="$root/home" supabase status -o env)"
extract() { printf '%s\n' "$local_status" | sed -n "s/^$1=\"\([^\"]*\)\"$/\1/p"; }
api="$(extract API_URL)"; dburl="$(extract DB_URL)"; anon="$(extract ANON_KEY)"; service="$(extract SERVICE_ROLE_KEY)"
[[ "$api" == http://127.0.0.1:54321 && "$dburl" == postgresql://postgres:postgres@127.0.0.1:54322/postgres ]] || die "nonlocal or unexpected stack endpoints"
[[ -n "$anon" && -n "$service" && "$anon" != "$service" ]] || die "local role keys unavailable"
[[ "$anon" != *$'\n'* && "$service" != *$'\n'* ]] || die "ambiguous status"
# Both JWTs generated by this disposable local stack; never log. No service key in VITE env.
env -i PATH="$qa_path" HOME="$root/home" QA_MODE=host QA_SOCKET="$sock" QA_LEDGER="$ledger" QA_UPSTREAM="$api" QA_LOCAL_ANON_KEY="$anon" QA_LOCAL_SERVICE_KEY="$service" "$node_bin" "$repo/scripts/qa-local/papelemi-ssr-proxy.mjs" >"$root/gate.log" 2>&1 &
gate_pid=$!
for _ in {1..20}; do [[ -S "$sock" ]] && break; sleep .2; done
[[ -S "$sock" && "$(curl --unix-socket "$sock" -fsS --max-time 2 http://localhost/__qa_health)" == papelemi-qa-host-gate ]] || die "host Unix gate unavailable"

# Write only local synthetic configuration. Source after dropping privileges, never as root.
envfile="$root/runtime.env"; umask 077
{
  printf 'export QA_REPO=%q QA_ROOT=%q QA_SOCKET=%q QA_LEDGER=%q QA_RESULT=%q\n' "$repo" "$root" "$sock" "$ledger" "$result"
  printf 'export QA_LOCAL_SERVICE_KEY=%q SUPABASE_SERVICE_ROLE_KEY=%q SUPABASE_PUBLISHABLE_KEY=%q VITE_SUPABASE_PUBLISHABLE_KEY=%q\n' "$service" "$service" "$anon" "$anon"
  printf 'export SUPABASE_URL=http://127.0.0.1:54321 VITE_SUPABASE_URL=http://127.0.0.1:54321 VITE_PAPELEMI_ENGINE_CATALOG_SSR=true PLAYWRIGHT_BROWSERS_PATH=%q CI=true\n' "$root/pw"
} >"$envfile"
unset local_status api dburl anon service
# Namespace is loopback-only and the app/browser run unprivileged. No app start if setup/proof fails.
sudo unshare --net -- bash -euc '
  ip link set lo up
  [[ "$(ip -o link show | wc -l)" -eq 1 ]]
  ! ip -4 route get 198.51.100.1 >/dev/null 2>&1
  ! ip -6 route get 2001:db8::1 >/dev/null 2>&1
  exec runuser -u "$1" -- env -i PATH="$2" HOME="$3" bash "$4" "$5"
' _ "$runner" "$qa_path" "$root/home" "$repo/scripts/qa-local/papelemi-ssr-runtime.sh" "$envfile" || die "isolated Start SSR/browser gate failed (no raw logs published)"
verify_fence
[[ -s "$result" ]] || die "missing local QA result"
cat "$result"
