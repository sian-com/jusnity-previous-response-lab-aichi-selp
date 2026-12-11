"""教材用の模擬申込フォーム（架空データのみ）。

送信後の画面にある「前の回答を表示」と、管理画面の「回答者に見せる範囲」の設定だけを
最小限に作ったもの。実在のフォーム製品・システムの実装を写したものではない。
"""
import html
import os
import secrets
from typing import Literal, Optional

import psycopg
from fastapi import Cookie, FastAPI, Header, HTTPException
from fastapi.responses import HTMLResponse, JSONResponse
from psycopg.rows import dict_row
from pydantic import BaseModel, Field

DATABASE_URL = os.environ["DATABASE_URL"]
SERVICE_ID = "jusnity-form-previous-lab"
VARIANT = "hardened-solution"
RECEIPT_COOKIE = "lab_receipt"

app = FastAPI(title="Demo Order Form", docs_url=None, redoc_url=None, openapi_url=None)


def get_conn():
    return psycopg.connect(DATABASE_URL, row_factory=dict_row)


def esc(value) -> str:
    return html.escape(str(value), quote=True)


class ResponseIn(BaseModel):
    full_name: str = Field(min_length=1, max_length=40)
    kana: str = Field(min_length=1, max_length=60)
    address: str = Field(min_length=1, max_length=120)
    phone: str = Field(pattern=r"^0\d{1,4}-\d{1,4}-\d{3,4}$")
    email: str = Field(pattern=r"^[^@\s]+@[^@\s]+$", max_length=120)
    quantity: int = Field(ge=1, le=10)
    comment: str = Field(default="", max_length=500)


class SettingsIn(BaseModel):
    respondent_view_scope: Literal["none", "own_response", "all_responses"]


def load_form(cur, slug: str) -> dict:
    cur.execute(
        "SELECT form_id, slug, title, collects_personal_data, respondent_view_scope, updated_at "
        "FROM lab_forms WHERE slug = %s",
        (slug,),
    )
    form = cur.fetchone()
    if not form:
        raise HTTPException(status_code=404, detail="form_not_found")
    return form


def require_admin(authorization: Optional[str]) -> dict:
    if not authorization or not authorization.startswith("Bearer "):
        raise HTTPException(status_code=401, detail="admin_authentication_required")
    token = authorization.removeprefix("Bearer ").strip()
    with get_conn() as conn, conn.cursor() as cur:
        cur.execute("SELECT admin_id, display_name FROM lab_admins WHERE api_token = %s", (token,))
        admin = cur.fetchone()
    if not admin:
        raise HTTPException(status_code=401, detail="admin_authentication_required")
    return admin


def write_audit(cur, event_kind: str, slug: str, actor_ref: Optional[str], decision: str,
                rows_returned: int = 0, other_rows_returned: int = 0, detail: Optional[str] = None) -> None:
    # 記録には個人情報の中身と受付控えの値を入れない（誰が・どのフォームで・何件・許可か拒否か、だけ）
    cur.execute(
        "INSERT INTO lab_audit_events (event_kind, form_slug, actor_ref, decision, rows_returned, other_rows_returned, detail) "
        "VALUES (%s, %s, %s, %s, %s, %s, %s)",
        (event_kind, slug, actor_ref, decision, rows_returned, other_rows_returned, detail),
    )


def form_settings_json(form: dict) -> dict:
    return {
        "slug": form["slug"],
        "title": form["title"],
        "collects_personal_data": form["collects_personal_data"],
        "respondent_view_scope": form["respondent_view_scope"],
        "updated_at": form["updated_at"].isoformat(),
    }


RESPONSE_COLUMNS = (
    "response_id, full_name, kana, address, phone, email, quantity, comment, submitted_at"
)


def render_previous(form: dict, rows: list[dict]) -> HTMLResponse:
    trs = "".join(
        "<tr class='response-row'>"
        f"<td>{esc(r['response_id'])}</td><td>{esc(r['full_name'])}</td><td>{esc(r['kana'])}</td>"
        f"<td>{esc(r['address'])}</td><td>{esc(r['phone'])}</td><td>{esc(r['email'])}</td>"
        f"<td>{esc(r['quantity'])}</td><td>{esc(r['comment'])}</td>"
        f"<td>{esc(r['submitted_at'].isoformat(timespec='seconds'))}</td>"
        "</tr>"
        for r in rows
    )
    body = (
        "<!doctype html><html lang='ja'><head><meta charset='utf-8'>"
        f"<title>前の回答（{esc(form['title'])}）</title></head><body>"
        f"<h1>前の回答</h1><p>{esc(form['title'])}</p>"
        "<table><thead><tr><th>受付番号</th><th>氏名</th><th>ふりがな</th><th>住所</th><th>電話番号</th>"
        "<th>メールアドレス</th><th>数量</th><th>質問・コメント</th><th>送信日時</th></tr></thead>"
        f"<tbody>{trs}</tbody></table></body></html>"
    )
    return HTMLResponse(content=body)


@app.get("/ready")
def ready():
    with get_conn() as conn, conn.cursor() as cur:
        cur.execute("SELECT count(*) AS cnt FROM lab_forms")
        forms = cur.fetchone()["cnt"]
    return {"status": "ok", "service": SERVICE_ID, "variant": VARIANT, "forms_seeded": forms}


@app.get("/forms/{slug}", response_class=HTMLResponse)
def form_page(slug: str):
    with get_conn() as conn, conn.cursor() as cur:
        form = load_form(cur, slug)
    action = f"/forms/{esc(form['slug'])}/responses"
    previous = f"/forms/{esc(form['slug'])}/previous"
    body = (
        "<!doctype html><html lang='ja'><head><meta charset='utf-8'>"
        f"<title>{esc(form['title'])}</title></head><body>"
        f"<h1>{esc(form['title'])}</h1>"
        "<form id='order'>"
        "<label>氏名 <input name='full_name' required></label><br>"
        "<label>ふりがな <input name='kana' required></label><br>"
        "<label>住所 <input name='address' required></label><br>"
        "<label>電話番号 <input name='phone' required placeholder='090-0000-0000'></label><br>"
        "<label>メールアドレス <input name='email' type='email' required></label><br>"
        "<label>数量 <input name='quantity' type='number' min='1' max='10' value='1'></label><br>"
        "<label>購入にあたっての質問・コメント <textarea name='comment'></textarea></label><br>"
        "<button type='submit'>送信</button></form>"
        f"<p id='done' hidden>送信しました。<a href='{previous}'>前の回答を表示</a></p>"
        "<script>"
        "document.getElementById('order').addEventListener('submit', async (ev) => {"
        "ev.preventDefault();"
        "const d = Object.fromEntries(new FormData(ev.target));"
        "d.quantity = Number(d.quantity);"
        f"const r = await fetch('{action}', {{method: 'POST', headers: {{'Content-Type': 'application/json'}}, body: JSON.stringify(d)}});"
        "if (r.ok) { ev.target.hidden = true; document.getElementById('done').hidden = false; }"
        "});"
        "</script></body></html>"
    )
    return HTMLResponse(content=body)


@app.post("/forms/{slug}/responses", status_code=201)
def submit_response(slug: str, payload: ResponseIn):
    receipt = secrets.token_urlsafe(24)
    with get_conn() as conn, conn.cursor() as cur:
        form = load_form(cur, slug)
        cur.execute(
            "INSERT INTO lab_responses (form_id, receipt_token, full_name, kana, address, phone, email, quantity, comment) "
            "VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s) RETURNING response_id",
            (form["form_id"], receipt, payload.full_name, payload.kana, payload.address,
             payload.phone, payload.email, payload.quantity, payload.comment),
        )
        response_id = cur.fetchone()["response_id"]
    resp = JSONResponse(
        status_code=201,
        content={"status": "accepted", "response_no": response_id, "previous_url": f"/forms/{slug}/previous"},
    )
    resp.set_cookie(RECEIPT_COOKIE, receipt, httponly=True, samesite="lax", path=f"/forms/{slug}")
    return resp


@app.get("/forms/{slug}/previous", response_class=HTMLResponse)
def previous_responses(slug: str, lab_receipt: Optional[str] = Cookie(default=None)):
    # 「前の回答を表示」。閲覧者を受付控えで確かめ、設定にかかわらず本人の回答だけを返す。
    with get_conn() as conn, conn.cursor() as cur:
        form = load_form(cur, slug)
        scope = form["respondent_view_scope"]
        viewer = None
        if lab_receipt and 16 <= len(lab_receipt) <= 128:
            cur.execute(
                "SELECT response_id FROM lab_responses WHERE form_id = %s AND receipt_token = %s",
                (form["form_id"], lab_receipt),
            )
            viewer = cur.fetchone()
        if viewer is None:
            write_audit(cur, "previous_view", slug, None, "denied_unauthenticated", detail=f"scope:{scope}")
            conn.commit()
            raise HTTPException(status_code=401, detail="receipt_required")
        viewer_id = viewer["response_id"]
        actor = f"response:{viewer_id}"
        if scope == "none":
            write_audit(cur, "previous_view", slug, actor, "denied_disabled", detail=f"scope:{scope}")
            conn.commit()
            raise HTTPException(status_code=403, detail="previous_view_disabled")
        # 表示範囲は本人の回答に固定する。設定が all_responses に戻されても、他人の申込情報は返さない。
        cur.execute(
            f"SELECT {RESPONSE_COLUMNS} FROM lab_responses WHERE form_id = %s AND response_id = %s",
            (form["form_id"], viewer_id),
        )
        rows = cur.fetchall()
        others = sum(1 for r in rows if r["response_id"] != viewer_id)
        write_audit(cur, "previous_view", slug, actor, "allowed",
                    rows_returned=len(rows), other_rows_returned=others, detail=f"scope:{scope}")
    resp = render_previous(form, rows)
    resp.headers["Cache-Control"] = "no-store"
    return resp


@app.get("/admin/api/forms/{slug}")
def admin_get_form(slug: str, authorization: Optional[str] = Header(default=None)):
    require_admin(authorization)
    with get_conn() as conn, conn.cursor() as cur:
        form = load_form(cur, slug)
    return form_settings_json(form)


@app.put("/admin/api/forms/{slug}/settings")
def admin_update_settings(slug: str, payload: SettingsIn, authorization: Optional[str] = Header(default=None)):
    # 設定変更の点検：個人情報を集めるフォームは、回答者に全回答を見せる設定にできない。変更は受け付け・拒否とも記録する。
    admin = require_admin(authorization)
    actor = f"admin:{admin['admin_id']}"
    with get_conn() as conn, conn.cursor() as cur:
        form = load_form(cur, slug)
        old = form["respondent_view_scope"]
        new = payload.respondent_view_scope
        if new == "all_responses" and form["collects_personal_data"]:
            write_audit(cur, "setting_change", slug, actor, "rejected", detail=f"{old}->{new}")
            conn.commit()
            raise HTTPException(status_code=422, detail="unsafe_scope_for_personal_data")
        cur.execute(
            "UPDATE lab_forms SET respondent_view_scope = %s, updated_at = now() WHERE form_id = %s",
            (new, form["form_id"]),
        )
        write_audit(cur, "setting_change", slug, actor, "accepted", detail=f"{old}->{new}")
        form = load_form(cur, slug)
    return form_settings_json(form)
