-- 教材用の模擬申込フォーム（架空データのみ）。実在のフォーム製品・システムの構成ではありません。

CREATE ROLE lab_app LOGIN PASSWORD 'lab_app_demo_pass' NOSUPERUSER NOCREATEDB NOCREATEROLE;

REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO lab_app;

-- 管理画面の利用者（教材用のデモ資格情報）
CREATE TABLE lab_admins (
    admin_id     SERIAL PRIMARY KEY,
    display_name TEXT NOT NULL,
    api_token    TEXT NOT NULL UNIQUE
);

-- フォームと、管理画面で決める「送信後の画面で回答者に見せる範囲」
--   none          : 前の回答を表示しない
--   own_response  : 回答者本人の回答だけを表示する
--   all_responses : そのフォームの全回答を表示する
-- 修正：新しく作るフォームの既定値は none（回答者に前の回答を見せない）。
CREATE TABLE lab_forms (
    form_id                SERIAL PRIMARY KEY,
    slug                   TEXT NOT NULL UNIQUE,
    title                  TEXT NOT NULL,
    collects_personal_data BOOLEAN NOT NULL,
    respondent_view_scope  TEXT NOT NULL DEFAULT 'none'
        CHECK (respondent_view_scope IN ('none', 'own_response', 'all_responses')),
    updated_at             TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 申込（回答）。receipt_token は送信した端末に Cookie で渡す受付控えの値
CREATE TABLE lab_responses (
    response_id   SERIAL PRIMARY KEY,
    form_id       INTEGER NOT NULL REFERENCES lab_forms(form_id),
    receipt_token TEXT NOT NULL UNIQUE,
    full_name     TEXT NOT NULL,
    kana          TEXT NOT NULL,
    address       TEXT NOT NULL,
    phone         TEXT NOT NULL,
    email         TEXT NOT NULL,
    quantity      INTEGER NOT NULL,
    comment       TEXT NOT NULL DEFAULT '',
    submitted_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 監査記録（前の回答の表示・設定変更）。氏名・住所・電話番号・メールアドレス・受付控えの値は入れない
CREATE TABLE lab_audit_events (
    event_id            BIGSERIAL PRIMARY KEY,
    occurred_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
    event_kind          TEXT NOT NULL,
    form_slug           TEXT NOT NULL,
    actor_ref           TEXT,
    decision            TEXT NOT NULL,
    rows_returned       INTEGER NOT NULL DEFAULT 0,
    other_rows_returned INTEGER NOT NULL DEFAULT 0,
    detail              TEXT
);

GRANT SELECT ON lab_admins TO lab_app;
-- 修正：アプリは表示範囲の設定と更新日時だけを書き換えられる（collects_personal_data を書き換えて点検を外せない）
GRANT SELECT ON lab_forms TO lab_app;
GRANT UPDATE (respondent_view_scope, updated_at) ON lab_forms TO lab_app;
GRANT SELECT, INSERT ON lab_responses TO lab_app;
GRANT USAGE ON SEQUENCE lab_responses_response_id_seq TO lab_app;
-- 修正：監査記録は追記だけ（読み出し・書き換え・削除はできない）
GRANT INSERT ON lab_audit_events TO lab_app;
GRANT USAGE ON SEQUENCE lab_audit_events_event_id_seq TO lab_app;

INSERT INTO lab_admins (display_name, api_token) VALUES ('デモ管理者', 'tok_admin_demo');

-- 修正：個人情報を集めるフォームは、送信後の画面で本人の回答だけを見せる設定にする
INSERT INTO lab_forms (slug, title, collects_personal_data, respondent_view_scope)
VALUES ('demo-towel', 'デモ記念タオル 購入申し込み', TRUE, 'own_response');

-- 架空の購入者6名（受付控えの値は推測できない乱数）
INSERT INTO lab_responses (form_id, receipt_token, full_name, kana, address, phone, email, quantity, comment)
SELECT f.form_id, md5(random()::text || clock_timestamp()::text || v.n::text), v.full_name, v.kana, v.address, v.phone, v.email, v.quantity, v.comment
FROM lab_forms f
CROSS JOIN (VALUES
    (1, '山田 太郎', 'ヤマダ タロウ', '東京都サンプル区一丁目1-1', '090-0000-0001', 'taro.yamada@example.invalid', 1, '色違いはありますか'),
    (2, '佐藤 花子', 'サトウ ハナコ', '東京都サンプル区二丁目2-2', '090-0000-0002', 'hanako.sato@example.invalid', 2, ''),
    (3, '鈴木 一郎', 'スズキ イチロウ', '東京都サンプル区三丁目3-3', '090-0000-0003', 'ichiro.suzuki@example.invalid', 1, '受け取りの時期を知りたいです'),
    (4, '高橋 美咲', 'タカハシ ミサキ', '東京都サンプル区四丁目4-4', '090-0000-0004', 'misaki.takahashi@example.invalid', 3, ''),
    (5, '田中 健太', 'タナカ ケンタ', '東京都サンプル区五丁目5-5', '090-0000-0005', 'kenta.tanaka@example.invalid', 1, '職場でまとめて買えますか'),
    (6, '伊藤 彩', 'イトウ アヤ', '東京都サンプル区六丁目6-6', '090-0000-0006', 'aya.ito@example.invalid', 2, '')
) AS v(n, full_name, kana, address, phone, email, quantity, comment)
WHERE f.slug = 'demo-towel'
ORDER BY v.n;
