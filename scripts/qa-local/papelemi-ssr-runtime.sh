#!/usr/bin/env bash
# Called only inside the loopback-only namespace by the reviewed host runner.
set -Eeuo pipefail
set +x
die() { echo "PapeLemi isolated runtime: $1" >&2; exit 1; }
# Independent block: the real local PostgREST mode is review-only until Docker DNS egress is proven.
die "PostgREST runtime disabled pending separate DNS fence approval"
[[ "$#" == 1 && "$1" == /tmp/papelemi-start-qa.*/runtime.env && "$(id -u)" != 0 ]] || die "invalid runtime invocation"
[[ "$(ip -o link show | wc -l)" == 1 ]] || die "network namespace contains unexpected interfaces"
ip link show lo | grep -q UP || die "loopback not enabled"
if ip -4 route get 198.51.100.1 >/dev/null 2>&1 || ip -6 route get 2001:db8::1 >/dev/null 2>&1; then die "nonlocal route exists"; fi
source "$1"
[[ "$QA_REPO" == /tmp/papelemi-start-qa.*/repo && "$QA_SOCKET" == "$QA_ROOT/gate.sock" ]] || die "unexpected sandbox paths"
[[ "$SUPABASE_URL" == http://127.0.0.1:54321 && "$VITE_SUPABASE_URL" == "$SUPABASE_URL" && "$VITE_PAPELEMI_ENGINE_CATALOG_SSR" == true ]] || die "runtime URL or flag mismatch"
[[ -n "$SUPABASE_SERVICE_ROLE_KEY" && "$SUPABASE_SERVICE_ROLE_KEY" == "$QA_LOCAL_SERVICE_KEY" && "$SUPABASE_PUBLISHABLE_KEY" == "$VITE_SUPABASE_PUBLISHABLE_KEY" && "$SUPABASE_SERVICE_ROLE_KEY" != "$SUPABASE_PUBLISHABLE_KEY" ]] || die "local key mismatch"
[[ -z "${VITE_SUPABASE_SERVICE_ROLE_KEY:-}" && -z "${SUPABASE_ACCESS_TOKEN:-}" && -z "${MERCADO_PAGO_ACCESS_TOKEN:-}" ]] || die "unexpected credential in runtime"
cd "$QA_REPO"
bridge_pid=""; dev_pid=""
cleanup() {
  set +e
  [[ -z "$dev_pid" ]] || kill -TERM -- "-$dev_pid" 2>/dev/null
  [[ -z "$bridge_pid" ]] || kill "$bridge_pid" 2>/dev/null
}
trap cleanup EXIT
# The only usable socket forwards to the pinned host-side local read-only gate.
QA_MODE=bridge QA_BRIDGE_PORT=54321 node scripts/qa-local/papelemi-ssr-proxy.mjs >"$QA_ROOT/bridge.log" 2>&1 &
bridge_pid=$!
for _ in {1..20}; do
  kill -0 "$bridge_pid" 2>/dev/null || die "bridge process exited"
  if [[ "$(curl --noproxy '*' -fsS --max-time 1 http://127.0.0.1:54321/__qa_health 2>/dev/null || true)" == papelemi-qa-host-gate ]]; then break; fi
  sleep .2
done
[[ "$(curl --noproxy '*' -fsS --max-time 1 http://127.0.0.1:54321/__qa_health)" == papelemi-qa-host-gate ]] || die "bridge preflight failed"
# Prove the read gate denies writes/unknown paths BEFORE app or build start. No DB request is forwarded.
[[ "$(curl --noproxy '*' -s -o /dev/null -w '%{http_code}' -X POST http://127.0.0.1:54321/rest/v1/products)" == 403 ]] || die "proxy did not reject POST"
[[ "$(curl --noproxy '*' -s -o /dev/null -w '%{http_code}' http://127.0.0.1:54321/rest/v1/orders)" == 403 ]] || die "proxy did not reject orders"
# The negative preflight ledger is verified and then cleared locally. No relabeling real test failures.
node -e 'const fs=require("node:fs");const p=process.argv[1];const a=fs.readFileSync(p,"utf8").trim().split("\n").map(JSON.parse);if(a.length!==2||!a.every(x=>x.kind==="rejected"))process.exit(1);fs.truncateSync(p,0)' "$QA_LEDGER" || die "proxy preflight ledger unexpected"
# Build with egress physically absent. Existing build includes focused unit tests, then vite build.
timeout 300 bun run build >"$QA_ROOT/build.log" 2>&1 || die "offline build failed"
# Known existing Start dev-server command; this is not claimed to run compiled deployment output.
setsid bun run dev --host 127.0.0.1 --port 4173 >"$QA_ROOT/dev.log" 2>&1 &
dev_pid=$!
code=000
for _ in {1..60}; do
  kill -0 "$dev_pid" 2>/dev/null || die "Start dev exited"
  code="$(curl --noproxy '*' -s -o /dev/null -w '%{http_code}' --max-time 2 http://127.0.0.1:4173/qa-nao-existe || true)"
  [[ "$code" != 404 ]] || break
  sleep 1
done
[[ "$code" == 404 && ! -s "$QA_LEDGER" ]] || die "unknown route readiness unexpectedly read catalog or failed"
PAPELEMI_LOCAL_POSTGREST_PROOF=1 timeout 240 node scripts/qa-local/papelemi-ssr-browser.mjs >"$QA_ROOT/test.log" 2>&1 || die "browser proof failed"
[[ -s "$QA_RESULT" ]] || die "result not generated"
