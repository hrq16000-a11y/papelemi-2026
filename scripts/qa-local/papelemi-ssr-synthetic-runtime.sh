#!/usr/bin/env bash
# Only called from the lo-only unprivileged synthetic namespace.
set -Eeuo pipefail
set +x
die() { echo "Synthetic transport runtime: $1" >&2; exit 1; }
[[ "$#" == 1 && "$1" == /tmp/papelemi-transport-qa.* && "$(id -u)" != 0 ]] || die "invalid runtime invocation"
[[ "$(ip -o link show | wc -l)" == 1 ]] || die "unexpected network interface"
ip link show lo | grep -q UP || die "loopback disabled"
if ip -4 route get 198.51.100.1 >/dev/null 2>&1 || ip -6 route get 2001:db8::1 >/dev/null 2>&1; then die "nonlocal route exists"; fi
export QA_ROOT="$1" QA_REPO="$1/repo" QA_LEDGER="$1/ledger.jsonl" QA_RESULT="$1/result.json" PLAYWRIGHT_BROWSERS_PATH="$1/pw" CI=true
export SUPABASE_URL=http://127.0.0.1:54321 VITE_SUPABASE_URL=http://127.0.0.1:54321 VITE_PAPELEMI_ENGINE_CATALOG_SSR=true
# Literal non-credentials for SDK transport only, not local or hosted keys.
export SUPABASE_SERVICE_ROLE_KEY=qa-transport-only-service-not-a-credential QA_LOCAL_SERVICE_KEY=qa-transport-only-service-not-a-credential
export SUPABASE_PUBLISHABLE_KEY=qa-transport-only-anon-not-a-credential VITE_SUPABASE_PUBLISHABLE_KEY=qa-transport-only-anon-not-a-credential
export PAPELEMI_SYNTHETIC_TRANSPORT=1
[[ -z "${SUPABASE_ACCESS_TOKEN:-}" && -z "${VITE_SUPABASE_SERVICE_ROLE_KEY:-}" && -z "${PAPELEMI_LOCAL_POSTGREST_PROOF:-}" ]] || die "unexpected credential or proof mode"
cd "$QA_REPO"
stub_pid=""; dev_pid=""
cleanup() {
  set +e
  [[ -z "$dev_pid" ]] || kill -TERM -- "-$dev_pid" 2>/dev/null
  [[ -z "$stub_pid" ]] || kill "$stub_pid" 2>/dev/null
}
trap cleanup EXIT
# Import only checked-in fixture module using existing Bun TS support; no app runtime yet.
bun scripts/qa-local/papelemi-ssr-synthetic-stub.mjs >"$QA_ROOT/stub.log" 2>&1 &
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
# Assert exactly the two intentional rejected preflights; no hide of subsequent failures.
node -e 'const fs=require("node:fs");const p=process.argv[1];const a=fs.readFileSync(p,"utf8").trim().split("\n").map(JSON.parse);if(a.length!==2||!a.every(x=>x.kind==="rejected"))process.exit(1);fs.truncateSync(p,0)' "$QA_LEDGER" || die "unexpected preflight ledger"
timeout 300 bun run build >"$QA_ROOT/build.log" 2>&1 || die "offline build failed"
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
PAPELEMI_SYNTHETIC_TRANSPORT_PROOF=1 timeout 240 node scripts/qa-local/papelemi-ssr-browser.mjs >"$QA_ROOT/test.log" 2>&1 || die "synthetic transport browser proof failed"
[[ -s "$QA_RESULT" ]] || die "synthetic result not generated"
