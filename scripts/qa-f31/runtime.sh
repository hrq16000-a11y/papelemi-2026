#!/usr/bin/env bash
# Only called from the lo-only unprivileged synthetic namespace.
set -Eeuo pipefail
set +x
die() { echo "Synthetic transport runtime: $1" >&2; exit 1; }
[[ "$#" == 6 && "$(basename "$1")" == papelemi-transport-qa.* && "$2" =~ ^[0-9]+$ && "$3" =~ ^[0-9]+$ ]] || die "invalid runtime invocation"
[[ "$(id -u)" != 0 && "$(id -u)" == "$2" && "$(id -g)" == "$3" && "$(id -G)" == "$3" ]] || die "UID/GID or supplementary groups not isolated"
awk '$1=="Groups:" {found=1;if(NF!=1)bad=1} END {exit !(found&&!bad)}' /proc/$$/status || die "supplementary kernel groups remain"
awk '$1 ~ /^Cap(Inh|Prm|Eff|Bnd|Amb):$/ {n++;if($2 !~ /^0+$/)bad=1} END {exit !(n==5&&!bad)}' /proc/$$/status || die "Linux capabilities remain"
awk '$1=="NoNewPrivs:" {found=1;if($2!="1")bad=1} END {exit !(found&&!bad)}' /proc/$$/status || die "no-new-privileges missing"
[[ "$(readlink /proc/self/ns/mnt)" != "$4" && "$(readlink /proc/self/ns/net)" != "$5" ]] || die "mount/network namespace not separate"
[[ "$(ip -o link show | wc -l)" == 1 ]] || die "unexpected network interface"
ip link show lo | grep -q UP || die "loopback disabled"
if ip -4 route get 198.51.100.1 >/dev/null 2>&1 || ip -6 route get 2001:db8::1 >/dev/null 2>&1; then die "nonlocal route exists"; fi
# No socket bridge or inherited AF_UNIX descriptor. Common host socket mounts are replaced
# locally; known alternate privileged sockets must not be reachable. Not a hostile-code FS sandbox.
[[ "$(readlink -f /var/run)" == /run ]] || die "unexpected /var/run alias"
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
for target in /run /tmp /var/tmp /dev/shm; do
  source="$(private_mount_source "$target")" || die mount-source
  visible_private_tmpfs "$target" "$source" &&
    [[ "$(cat "$target/.papelemi-qa-private-mount")" == private-qa-mount &&
       -z "$(find "$target" -type s -print -quit)" ]] || die "private socket mount not proven: $target"
done
for socket in /run/docker.sock /var/run/docker.sock /run/containerd/containerd.sock /var/run/podman/podman.sock "$6/.docker/run/docker.sock" "$6/.local/share/containers/podman/podman.sock"; do
  [[ ! -S "$socket" || ! -w "$socket" ]] || die "host privileged socket reachable"
done
for fd in /proc/$$/fd/*; do
  target="$(readlink "$fd" 2>/dev/null || true)"
  [[ "$target" != socket:* ]] || die "inherited socket descriptor"
done
[[ -z "${DOCKER_HOST:-}" && -z "${CONTAINER_HOST:-}" && -z "${SSH_AUTH_SOCK:-}" && -z "${DBUS_SESSION_BUS_ADDRESS:-}" && -z "${XDG_RUNTIME_DIR:-}" ]] || die "host socket environment remains"
echo "Synthetic QA privilege + network preflight passed"
export QA_ROOT="$1" QA_REPO="$1/repo" QA_LEDGER="$1/ledger.jsonl" QA_RESULT="$1/result.json" PLAYWRIGHT_BROWSERS_PATH="$1/pw" CI=true
export SUPABASE_URL=http://127.0.0.1:54321 VITE_SUPABASE_URL=http://127.0.0.1:54321 VITE_PAPELEMI_ENGINE_CATALOG_SSR=true
# Literal non-credentials for SDK transport only, not local or hosted keys.
export SUPABASE_SERVICE_ROLE_KEY=qa-transport-only-service-not-a-credential QA_LOCAL_SERVICE_KEY=qa-transport-only-service-not-a-credential
export SUPABASE_PUBLISHABLE_KEY=qa-transport-only-anon-not-a-credential VITE_SUPABASE_PUBLISHABLE_KEY=qa-transport-only-anon-not-a-credential
export PAPELEMI_SYNTHETIC_TRANSPORT=1 PAPELEMI_SYNTHETIC_F31=1
[[ -z "${MERCADO_PAGO_ACCESS_TOKEN:-}" && -z "${LOVABLE_API_KEY:-}" && -z "${SUPABASE_ACCESS_TOKEN:-}" && -z "${VITE_SUPABASE_SERVICE_ROLE_KEY:-}" && -z "${PAPELEMI_LOCAL_POSTGREST_PROOF:-}" ]] || die "unexpected credential or proof mode"
cd "$QA_REPO"
stub_pid=""; dev_pid=""
cleanup() {
  set +e
  [[ -z "$dev_pid" ]] || kill -TERM -- "-$dev_pid" 2>/dev/null
  [[ -z "$stub_pid" ]] || kill "$stub_pid" 2>/dev/null
}
trap cleanup EXIT
# Import only checked-in fixture module using existing Bun TS support; no app runtime yet.
bun scripts/qa-f31/stub.mjs >"$QA_ROOT/stub.log" 2>&1 &
stub_pid=$!
for _ in {1..20}; do
  kill -0 "$stub_pid" 2>/dev/null || die "fixture transport exited"
  if [[ "$(curl --noproxy '*' -fsS --max-time 1 http://127.0.0.1:54321/__qa_health 2>/dev/null || true)" == papelemi-qa-synthetic-transport ]]; then break; fi
  sleep .2
done
[[ "$(curl --noproxy '*' -fsS --max-time 1 http://127.0.0.1:54321/__qa_health)" == papelemi-qa-synthetic-transport ]] || die "fixture transport not ready"
# Reject mutations and private paths even when they use the literal synthetic credential/profile.
qa_code() {
  curl --noproxy '*' -s -o /dev/null -w '%{http_code}' --max-time 2     -H "apikey: $SUPABASE_SERVICE_ROLE_KEY" -H 'Accept-Profile: papelemi_engine' "$@"
}
[[ "$(qa_code -X POST http://127.0.0.1:54321/rest/v1/products)" == 403 ]] || die "fixture accepted mutation"
[[ "$(qa_code http://127.0.0.1:54321/rest/v1/orders)" == 403 ]] || die "fixture accepted private table"
[[ "$(qa_code -X POST http://127.0.0.1:54321/rest/v1/rpc/create_order_with_items)" == 403 ]] || die "fixture accepted unauthenticated synthetic RPC"
# Assert exactly the three intentional rejected preflights; no hide of subsequent failures.
node -e 'const fs=require("node:fs");const p=process.argv[1];const a=fs.readFileSync(p,"utf8").trim().split("\n").map(JSON.parse);if(a.length!==3||!a.every(x=>x.kind==="rejected"))process.exit(1);fs.truncateSync(p,0)' "$QA_LEDGER" || die "unexpected preflight ledger"
timeout 300 bun run build >"$QA_ROOT/build.log" 2>&1 || die "offline build failed"
NODE_OPTIONS="--import=$QA_REPO/scripts/qa-f31/ibge-preload.mjs" setsid bun run dev --host 127.0.0.1 --port 4173 >"$QA_ROOT/dev.log" 2>&1 &
dev_pid=$!
code=000
for _ in {1..60}; do
  kill -0 "$dev_pid" 2>/dev/null || die "Start dev exited"
  code="$(curl --noproxy '*' -s -o /dev/null -w '%{http_code}' --max-time 2 http://127.0.0.1:4173/qa-nao-existe || true)"
  [[ "$code" != 404 ]] || break
  sleep 1
done
[[ "$code" == 404 && ! -s "$QA_LEDGER" ]] || die "unknown route readiness unexpectedly read catalog or failed"
if ! PAPELEMI_SYNTHETIC_TRANSPORT_PROOF=1 timeout 240 node scripts/qa-f31/browser.mjs >"$QA_ROOT/test.log" 2>&1; then
  # Never emit the raw browser log. Only an exact static stage allowlist.
  stage="$(grep -E '^PAPELEMI_QA_STAGE=(browser-launch|(preflight|rpc|shipping)-(navigate|initial-quote|fields|city|freight|ready|rejection|retry)|browser-privacy|write-report)$' "$QA_ROOT/test.log" | tail -n 1 || true)"
  if [[ -n "$stage" ]]; then printf '%s\n' "$stage"; else printf '%s\n' 'PAPELEMI_QA_STAGE=before-first-check'; fi
  grep -E '^PAPELEMI_F31_DIAG=(local-post-path|local-post-header|local-post-fixture-slug|local-post-payload|local-post-other|local-other|external-other|pageerror|console-error|service-key-leak|script-body-unavailable|stub-(control-shape|control-case|credential|post-auth|rate-limit-shape|order-shape|stale-order-reached-rpc|method-profile|url|path|select|order|in-unrecognized|query|unknown-field|invalid-request)|nonlocal-fetch-rejected|quote-post-present|quote-post-absent|order-post-present|order-post-absent|municipality-post-present|municipality-post-absent|ibge-present|ibge-absent)$' "$QA_ROOT/test.log" | sort -u || true
  die "synthetic transport browser proof failed"
fi
[[ -s "$QA_RESULT" ]] || die "synthetic result not generated"
