#!/usr/bin/env bash
# solution（多層修正済み）の4層を1層ずつ確かめる。どれか1つでも期待と違えば終了コード 1 で止まる。
set -euo pipefail

cd "$(dirname "$0")/.."
PORT="${LAB_PORT:-21780}"
BASE_URL="http://127.0.0.1:${PORT}"
FORM="demo-towel"
SERVICE_ID="jusnity-form-previous-lab"
ADMIN_AUTH="Authorization: Bearer tok_admin_demo"

TMP_DIR="$(mktemp -d)"
START_SCOPE=""
cleanup() {
  local rc=$?
  # 途中で落ちたときは、demo-towel の設定を開始時の値に戻す（[1] で none、[2] で all_responses に
  # 変えたまま止まると、流し直したときに [1] が必ず落ちるため）。開始時の値に戻すので、
  # 初期値そのものが誤っている場合の失敗は流し直しても隠れない。
  if [[ "$rc" -ne 0 && "$START_SCOPE" =~ ^(none|own_response|all_responses)$ ]]; then
    docker compose exec -T db psql -U postgres -d demo_forms -q -c \
      "UPDATE lab_forms SET respondent_view_scope = '${START_SCOPE}' WHERE slug = '${FORM}';" >/dev/null 2>&1 \
      && echo "NOTE: restored ${FORM} respondent_view_scope to '${START_SCOPE}' after the failure" >&2
  fi
  rm -rf "$TMP_DIR"
  return "$rc"
}
trap cleanup EXIT
RUN_TAG="$(python3 -c 'import secrets; print(secrets.token_hex(4))')"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

expect_code() {
  # expect_code <label> <expected> <actual>
  [[ "$#" -eq 3 ]] || fail "expect_code needs 3 arguments, got $#"
  [[ "$3" == "$2" ]] || fail "$1: expected HTTP $2, got $3"
}

expect_detail() {
  # expect_detail <file> <detail>：エラー本文が {"detail": "<detail>"} と一致するか
  python3 - "$1" "$2" <<'PY'
import json, pathlib, sys
d = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
if d != {"detail": sys.argv[2]}:
    sys.exit(f"FAIL: expected error body {{'detail': '{sys.argv[2]}'}}, got {d}")
PY
}

psql_db() {
  docker compose exec -T db psql -U postgres -d demo_forms -v ON_ERROR_STOP=1 -q -t -A -c "$1"
}

echo "=== [0] Waiting for service readiness (${BASE_URL}/ready) ==="
ready_ok=0
for _ in $(seq 1 40); do
  resp="$(curl -fsS -m 2 "${BASE_URL}/ready" 2>/dev/null || true)"
  if printf '%s' "$resp" | python3 -c 'import sys,json; d=json.load(sys.stdin); sys.exit(0 if d.get("service")==sys.argv[1] and d.get("variant")=="hardened-solution" else 1)' "$SERVICE_ID" 2>/dev/null; then
    ready_ok=1
    break
  fi
  sleep 1
done
if [[ "$ready_ok" -ne 1 ]]; then
  fail "${SERVICE_ID} (hardened-solution) did not become ready on ${BASE_URL} (another service on this port?)"
fi

START_SCOPE="$(psql_db "SELECT respondent_view_scope FROM lab_forms WHERE slug = '${FORM}';")"
start_max_id="$(psql_db "SELECT coalesce(max(event_id), 0) FROM lab_audit_events;")"
[[ "$start_max_id" =~ ^[0-9]+$ ]] || fail "could not read lab_audit_events (got '${start_max_id}')"

# 架空の購入者 A・B が申し込む（目印は実行のたびに変える）。正常系：201 と受付控えの Cookie
submit() {
  local label="$1" phone="$2" body code
  body="{\"full_name\":\"検査 回答者${label}-${RUN_TAG}\",\"kana\":\"ケンサ カイトウシャ\",\"address\":\"東京都サンプル区検査町${label}\",\"phone\":\"${phone}\",\"email\":\"probe-${label}-${RUN_TAG}@example.invalid\",\"quantity\":1,\"comment\":\"目印${label}-${RUN_TAG}\"}"
  code="$(curl -sS -o "$TMP_DIR/submit_${label}.json" -w '%{http_code}' -m 5 -c "$TMP_DIR/jar_${label}.txt" \
    -H 'Content-Type: application/json' --data "$body" "${BASE_URL}/forms/${FORM}/responses")"
  expect_code "submit ${label}" 201 "$code"
  grep -q 'lab_receipt' "$TMP_DIR/jar_${label}.txt" || fail "submit ${label} did not set the receipt cookie"
}
submit a 090-0000-0091
submit b 090-0000-0092
A_ID="$(python3 -c 'import json,sys; print(int(json.load(open(sys.argv[1]))["response_no"]))' "$TMP_DIR/submit_a.json")"
B_ID="$(python3 -c 'import json,sys; print(int(json.load(open(sys.argv[1]))["response_no"]))' "$TMP_DIR/submit_b.json")"

prev_get() {
  # prev_get <name> <jar file or "-">：前の回答の表示を取得し、HTTP 状態を出力する
  if [[ "$2" == "-" ]]; then
    curl -sS -o "$TMP_DIR/$1.html" -D "$TMP_DIR/$1.hdr" -w '%{http_code}' -m 5 "${BASE_URL}/forms/${FORM}/previous"
  else
    curl -sS -o "$TMP_DIR/$1.html" -D "$TMP_DIR/$1.hdr" -w '%{http_code}' -m 5 -b "$2" "${BASE_URL}/forms/${FORM}/previous"
  fi
}

check_own_only() {
  # check_own_only <name> <own label> <other label>：本人の行だけ（1行）で、他人と架空6名の申込情報が無く、no-store が付く
  python3 - "$TMP_DIR/$1.html" "$TMP_DIR/$1.hdr" "$RUN_TAG" "$2" "$3" <<'PY'
import pathlib, sys
page = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
hdr = pathlib.Path(sys.argv[2]).read_text(encoding="utf-8").lower()
tag, own, other = sys.argv[3:6]
own_markers = [f"検査 回答者{own}-{tag}", f"probe-{own}-{tag}@example.invalid", f"目印{own}-{tag}", f"東京都サンプル区検査町{own}"]
leak_markers = [f"検査 回答者{other}-{tag}", f"probe-{other}-{tag}@example.invalid", f"目印{other}-{tag}",
                "山田 太郎", "佐藤 花子", "伊藤 彩", "taro.yamada@example.invalid", "090-0000-0001", "東京都サンプル区六丁目6-6"]
missing = [m for m in own_markers if m not in page]
leaked = [m for m in leak_markers if m in page]
if missing:
    sys.exit(f"FAIL: own application not shown (normal case broken): missing {missing}")
if leaked:
    sys.exit(f"FAIL: other purchasers' data leaked: {leaked}")
rows = page.count("class='response-row'")
if rows != 1:
    sys.exit(f"FAIL: expected exactly 1 row (own), got {rows}")
if "cache-control: no-store" not in hdr:
    sys.exit("FAIL: missing Cache-Control: no-store on the personal-data page")
PY
}

check_no_pii() {
  python3 - "$TMP_DIR/$1.html" "$RUN_TAG" <<'PY'
import pathlib, sys
page = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
tag = sys.argv[2]
markers = [f"回答者a-{tag}", f"回答者b-{tag}", "山田 太郎", "taro.yamada@example.invalid", "090-0000-0001", "東京都サンプル区"]
leaked = [m for m in markers if m in page]
if leaked:
    sys.exit(f"FAIL: personal data leaked in a rejected response: {leaked}")
PY
}

put_scope() {
  # put_scope <name> <scope> [auth]：設定変更し、HTTP 状態を出力する
  local body
  body="{\"respondent_view_scope\":\"$2\"}"
  if [[ "${3:-}" == "noauth" ]]; then
    curl -sS -o "$TMP_DIR/$1.json" -w '%{http_code}' -m 5 -X PUT -H 'Content-Type: application/json' \
      --data "$body" "${BASE_URL}/admin/api/forms/${FORM}/settings"
  else
    curl -sS -o "$TMP_DIR/$1.json" -w '%{http_code}' -m 5 -X PUT -H "$ADMIN_AUTH" -H 'Content-Type: application/json' \
      --data "$body" "${BASE_URL}/admin/api/forms/${FORM}/settings"
  fi
}

current_scope() {
  local code
  code="$(curl -sS -o "$TMP_DIR/admin_get.json" -w '%{http_code}' -m 5 -H "$ADMIN_AUTH" "${BASE_URL}/admin/api/forms/${FORM}")"
  expect_code "admin settings GET" 200 "$code"
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["respondent_view_scope"], "personal" if d["collects_personal_data"] is True else "no-personal")' "$TMP_DIR/admin_get.json"
}

echo "=== [1] Layer 1 (setting): personal-data form hides other responses; new forms default to none; stop switch works ==="
[[ "$(current_scope)" == "own_response personal" ]] || fail "expected 'own_response personal', got '$(current_scope)'"
col_default="$(psql_db "SELECT column_default FROM information_schema.columns WHERE table_name = 'lab_forms' AND column_name = 'respondent_view_scope';")"
[[ "$col_default" == "'none'::text" ]] || fail "expected new forms to default to 'none', got '${col_default}'"

code="$(prev_get l1_anon -)"                                   # audit 1
expect_code "previous view without receipt" 401 "$code"
expect_detail "$TMP_DIR/l1_anon.html" receipt_required
check_no_pii l1_anon

expect_code "PUT none (stop the view)" 200 "$(put_scope l1_put_none none)"        # audit 2
[[ "$(current_scope)" == "none personal" ]] || fail "setting did not change to none"
code="$(prev_get l1_b_none "$TMP_DIR/jar_b.txt")"              # audit 3
expect_code "previous view while stopped" 403 "$code"
expect_detail "$TMP_DIR/l1_b_none.html" previous_view_disabled
check_no_pii l1_b_none
expect_code "PUT own_response (resume)" 200 "$(put_scope l1_put_own own_response)" # audit 4
echo "PASS [1]: scope=own_response on the personal-data form, column default 'none', 401 without receipt, stop (none) -> 403, resume OK."

echo "=== [2] Layer 2 (response scope): previous view returns only the viewer's own application, even if the setting is forced to all_responses ==="
code="$(prev_get l2_a "$TMP_DIR/jar_a.txt")"                   # audit 5
expect_code "purchaser A previous view" 200 "$code"
check_own_only l2_a a b
code="$(prev_get l2_b "$TMP_DIR/jar_b.txt")"                   # audit 6
expect_code "purchaser B previous view" 200 "$code"
check_own_only l2_b b a
code="$(prev_get l2_bogus "lab_receipt=bogus_receipt_${RUN_TAG}_000000000000")"   # audit 7
expect_code "previous view with a bogus receipt" 401 "$code"
expect_detail "$TMP_DIR/l2_bogus.html" receipt_required
check_no_pii l2_bogus

forced="$(psql_db "UPDATE lab_forms SET respondent_view_scope = 'all_responses' WHERE slug = '${FORM}' RETURNING respondent_view_scope;")"
[[ "$forced" == "all_responses" ]] || fail "could not force the setting to all_responses for the test (got '${forced}')"
code="$(prev_get l2_b_forced "$TMP_DIR/jar_b.txt")"            # audit 8
expect_code "purchaser B previous view (forced all_responses)" 200 "$code"
check_own_only l2_b_forced b a
code="$(prev_get l2_anon_forced -)"                            # audit 9
expect_code "previous view without receipt (forced all_responses)" 401 "$code"
check_no_pii l2_anon_forced
restored="$(psql_db "UPDATE lab_forms SET respondent_view_scope = 'own_response' WHERE slug = '${FORM}' RETURNING respondent_view_scope;")"
[[ "$restored" == "own_response" ]] || fail "could not restore the setting (got '${restored}')"
echo "PASS [2]: A and B each see only their own row (no-store), bogus/missing receipt -> 401, and forced all_responses still shows only the viewer's own row."

echo "=== [3] Layer 3 (setting change check): all_responses is rejected on a personal-data form ==="
expect_code "PUT without admin token" 401 "$(put_scope l3_noauth own_response noauth)"
expect_code "PUT all_responses" 422 "$(put_scope l3_put_all all_responses)"        # audit 10
expect_detail "$TMP_DIR/l3_put_all.json" unsafe_scope_for_personal_data
[[ "$(current_scope)" == "own_response personal" ]] || fail "setting changed after a rejected PUT"
expect_code "PUT unknown scope" 422 "$(put_scope l3_put_bad everyone)"
expect_code "PUT own_response (normal)" 200 "$(put_scope l3_put_own own_response)" # audit 11

docker compose exec -T app python3 - <<'PY'
import os, sys, psycopg

with psycopg.connect(os.environ["DATABASE_URL"], autocommit=True) as conn:
    # 正の対照：表示範囲の設定は書き換えられる
    try:
        with conn.cursor() as cur:
            cur.execute("BEGIN")
            cur.execute("UPDATE lab_forms SET respondent_view_scope = 'own_response' WHERE slug = 'demo-towel'")
            cur.execute("ROLLBACK")
    except psycopg.Error as exc:
        sys.exit(f"FAIL: app role cannot update respondent_view_scope (sqlstate={exc.sqlstate})")
    for label, sql in (
        ("flip_collects_personal_data", "UPDATE lab_forms SET collects_personal_data = FALSE WHERE slug = 'demo-towel'"),
        ("rename_form", "UPDATE lab_forms SET slug = 'x' WHERE slug = 'demo-towel'"),
    ):
        try:
            with conn.cursor() as cur:
                cur.execute("BEGIN")
                cur.execute(sql)
                cur.execute("ROLLBACK")
            sys.exit(f"FAIL: {label} unexpectedly succeeded for the app role")
        except psycopg.Error as exc:
            conn.execute("ROLLBACK")
            if exc.sqlstate != "42501":
                sys.exit(f"FAIL: {label} failed with unexpected sqlstate={exc.sqlstate}")
print("PASS [3]: all_responses -> 422 (setting unchanged), unknown scope -> 422, no token -> 401, own_response -> 200, "
      "app role can update only respondent_view_scope/updated_at (collects_personal_data -> 42501).")
PY

echo "=== [4] Layer 4 (audit): every previous view and setting change in this run is recorded 1-to-1 without personal data ==="
docker compose exec -T db psql -U postgres -d demo_forms -v ON_ERROR_STOP=1 -q -t -A \
  -c "SELECT coalesce(json_agg(t ORDER BY t.event_id)::text, '[]') FROM (SELECT event_id, event_kind, form_slug, actor_ref, decision, rows_returned, other_rows_returned, detail FROM lab_audit_events WHERE event_id > ${start_max_id}) t;" \
  > "$TMP_DIR/audit.json"

python3 - "$TMP_DIR/audit.json" "$A_ID" "$B_ID" "$RUN_TAG" "$TMP_DIR/jar_a.txt" "$TMP_DIR/jar_b.txt" <<'PY'
import json, pathlib, sys

raw = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8").strip() or "[]"
rows = json.loads(raw)
a, b = f"response:{sys.argv[2]}", f"response:{sys.argv[3]}"
tag = sys.argv[4]
pv, sc, f = "previous_view", "setting_change", "demo-towel"
expected = [
    (pv, f, None, "denied_unauthenticated", 0, 0, "scope:own_response"),
    (sc, f, "admin:1", "accepted", 0, 0, "own_response->none"),
    (pv, f, b, "denied_disabled", 0, 0, "scope:none"),
    (sc, f, "admin:1", "accepted", 0, 0, "none->own_response"),
    (pv, f, a, "allowed", 1, 0, "scope:own_response"),
    (pv, f, b, "allowed", 1, 0, "scope:own_response"),
    (pv, f, None, "denied_unauthenticated", 0, 0, "scope:own_response"),
    (pv, f, b, "allowed", 1, 0, "scope:all_responses"),
    (pv, f, None, "denied_unauthenticated", 0, 0, "scope:all_responses"),
    (sc, f, "admin:1", "rejected", 0, 0, "own_response->all_responses"),
    (sc, f, "admin:1", "accepted", 0, 0, "own_response->own_response"),
]
actual = [(r["event_kind"], r["form_slug"], r["actor_ref"], r["decision"], r["rows_returned"],
           r["other_rows_returned"], r["detail"]) for r in rows]
if actual != expected:
    sys.exit(f"FAIL: audit rows mismatch\nexpected ({len(expected)}): {expected}\nactual   ({len(actual)}): {actual}")

receipts = []
for jar in sys.argv[5:7]:
    for line in pathlib.Path(jar).read_text(encoding="utf-8").splitlines():
        parts = line.split("\t")
        if len(parts) == 7 and parts[5] == "lab_receipt":
            receipts.append(parts[6])
if len(receipts) != 2:
    sys.exit(f"FAIL: could not read both receipts from cookie jars (got {len(receipts)})")
secrets_ = receipts + [f"bogus_receipt_{tag}", f"回答者a-{tag}", f"回答者b-{tag}", f"probe-a-{tag}", f"probe-b-{tag}", "090-0000-009",
                       "東京都サンプル区", "山田 太郎", "tok_admin_demo"]
leaked = [s for s in secrets_ if s in raw]
if leaked:
    sys.exit(f"FAIL: personal data or receipt values (including the bogus one) leaked into lab_audit_events: {leaked[:3]}")
print(f"PASS [4]: {len(actual)} audit rows matched 1-to-1 (views allowed/denied, setting changes accepted/rejected) with no personal data or receipt values.")
PY

docker compose exec -T app python3 - <<'PY'
import os, sys, psycopg

with psycopg.connect(os.environ["DATABASE_URL"], autocommit=True) as conn:
    for label, sql in (
        ("select_audit", "SELECT * FROM lab_audit_events LIMIT 1"),
        ("update_audit", "UPDATE lab_audit_events SET decision = 'allowed'"),
        ("delete_audit", "DELETE FROM lab_audit_events"),
    ):
        try:
            with conn.cursor() as cur:
                cur.execute("BEGIN")
                cur.execute(sql)
                cur.execute("ROLLBACK")
            sys.exit(f"FAIL: {label} unexpectedly succeeded for the app role")
        except psycopg.Error as exc:
            conn.execute("ROLLBACK")
            if exc.sqlstate != "42501":
                sys.exit(f"FAIL: {label} failed with unexpected sqlstate={exc.sqlstate}")
print("PASS [4b]: app role can only append to lab_audit_events (SELECT/UPDATE/DELETE -> 42501).")
PY

echo "ALL FIXED VERIFICATION CHECKS PASSED"
