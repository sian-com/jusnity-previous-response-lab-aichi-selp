# jusnity-previous-response-lab-aichi-selp（`solution` ブランチ：多層修正の解答）

2026年6月3日に名古屋市が公表した「[「アジア・アジアパラ競技大会 NAGOYAビジョン PRグッズ販売」受託事業者による個人情報の漏えいについて](https://www.city.nagoya.jp/houdou/3003942/3003945/3004801.html)」で示された構造（管理者側のウェブ画面の設定の誤りで、購入後の画面から他の購入者の申込情報が見えた）に対する、多層修正済みの解答ブランチです（非公式の学習用リポジトリ）。

解説記事（公式発表の整理・多層対策・AIエージェント修正の実測）：[前の回答の表示から他の購入者の申込情報が見えた事例とDocker公開ラボ（Jusnity）](https://jusnity.shian.space/blog/previous-response-lab-aichi-selp/)

> **重要な注意・利用境界（必ず確認してください）**
>
> - 本教材は株式会社志庵（Jusnity）が作成した**非公式の架空データ教材**です。名古屋市、一般社団法人愛知県セルプセンター、フォームの提供元のいずれとも提携・認定・公式の関係はありません。
> - 公式発表は、使ったフォームの製品名・サービス名、誤った設定項目の名前と中身、閲覧を止めた方法を公表していません。本リポジトリはそれらを推測・再現したものではなく、公表された構造を教材用に創作した小さなアプリ（FastAPI＋PostgreSQL＋Nginx）で置き換えたものです。特定のフォーム製品の挙動を示すものではありません。
> - 第三者が管理するシステムへ検証スクリプトや特殊なリクエストを実行しないでください。実在する個人情報や認証情報を投入しないでください。データはすべて架空です（山田 太郎、東京都サンプル区、`090-0000-00xx`、`@example.invalid`）。
> - 本ブランチは「表示範囲の設定・本人の回答への固定・設定変更の点検・監査記録」の学習範囲に絞った実装です。教材用のデモ資格情報（固定の管理トークン `tok_admin_demo`・固定DBパスワード）を含むため、インターネットへ公開したり、本番・社内システムへ流用したりしないでください（実運用では管理者の認証と権限分け、受付控えの有効期限、CSRF 対策、TLS 終端、監査記録の外部への転送などが別に要ります）。
> - **隔離条件**：**Docker Engine 28.0.0 以降**を推奨します（28.0.0 未満では `127.0.0.1` にだけ出した公開ポートへ、同じ L2 セグメントの他端末から届く場合があるため、旧版では隔離された演習環境でのみ実行してください）。`main` の「前の回答を表示」は認証なしの GET で全員分の申込情報を返すため、起動中は不審な外部サイトをブラウザで開かないでください。演習を終えたら必ず `docker compose down -v` でコンテナとボリュームを削除してください。

## ブランチ構成（演習用）

| ブランチ | 中身 | 用途 |
|---|---|---|
| `main` | **脆弱性のある構成のみ** ＋ `scripts/reproduce.sh` | 問題の再現と、人またはAIエージェントによる多層修正の練習（解答なし） |
| `solution`（現在） | **多層修正済みの構成** ＋ `scripts/verify_fixed.sh` | 修正後の答え合わせ用 |

## 構成図（`solution` ブランチ）

```text
[購入者のブラウザ] ──▶ [Nginx :21780] ──▶ [FastAPI :8000] ──▶ [PostgreSQL]
                        127.0.0.1 だけ       frontend/backend     backend（internal）

 1. POST /forms/demo-towel/responses   申し込み（受付控えの Cookie lab_receipt を受け取る）
 2. GET  /forms/demo-towel/previous    「前の回答を表示」
      └ [設定層]     demo-towel は own_response。新しいフォームの既定値は none
      └ [表示範囲層] 受付控えで本人を確かめ、本人の1行だけを返す（all_responses に戻されても同じ）。
                     受付控えが無い・誤り → 401、設定 none → 403、Cache-Control: no-store
 3. PUT /admin/api/forms/demo-towel/settings
      └ [点検層]     個人情報を集めるフォームを all_responses にする変更は 422。
                     アプリの DB ロールは collects_personal_data を書き換えられない
 4. lab_audit_events
      └ [記録層]     表示（allowed／denied_*）と設定変更（accepted／rejected）を、
                     個人情報と受付控えの値を入れずに追記する。アプリの DB ロールは追記だけ
```

## 公式発表の事実と教材用に創作した実装の境界

| 公式発表（名古屋市、2026年6月3日）で確認できる事実 | 教材用に創作した実装（実際のシステムの推定・特定ではありません） |
|---|---|
| 原因は「管理者側のウェブ画面設定誤り」（再発防止の節では「管理側のウェブ画面設定ミス」）。購入者が購入後の画面で申込情報を確認すると、本人を含むこれまでの購入者26名分の個人情報を含む申込情報が閲覧可能な状態だった | フォームごとの設定 `respondent_view_scope`（`none`／`own_response`／`all_responses`）を作り、`main` では個人情報を集めるフォーム `demo-towel` を `all_responses` にした。**この設定の仕組みは、公表された【前の回答を表示】という語から作った教材用の仮定です** |
| 購入者から、回答済のフォームから【前の回答を表示】にアクセスしたところ本人以外の個人情報を含む申請状況が表示される、と連絡があった（6月2日14時00分） | `main` では、`GET /forms/demo-towel/previous` が、`all_responses` のときは閲覧者を確かめずに全行を返す（受付控えの Cookie が無くても返る）。このブランチでは受付控えで本人を確かめ、本人の1行だけを返す |
| 漏えいした項目は、26名分の住所・氏名・ふりがな・電話番号・メールアドレス・購入にあたっての質問・コメント | 申込テーブル `lab_responses` に同じ種類の列を置き、架空の購入者6名を入れた（人数は26名にしていない） |
| 6月2日14時00分に購入者からの連絡で発覚、14時35分に当該ページで閲覧を不可とする処理が完了 | 閲覧を止める操作として、設定を `none` にすると前の回答の表示が止まる（停止の方法は公表されていないため教材用の仮定） |
| 再発防止は受託事業者への指導2点（同じことが起きないよう徹底すること、従事者への指導）。具体的な技術的対策は書かれていない | 教材用に足した関連対策：表示範囲を本人の回答に固定するコード、個人情報フォームで `all_responses` を拒む設定変更時の点検、表示と設定変更の監査記録（`solution` で実装） |
| 外部からの攻撃や不正アクセスの有無、実際に他人の情報を見た人数・回数、ログを調べたかは書かれていない | 公表されていない点は再現していない。`lab_audit_events` は「事後に何回表示されたかを数えられるようにする」ための教材用の記録 |

## 必要環境

- **OS / シェル**：macOS / Linux（Windows は WSL2）
- **Docker / Docker Compose v2**：Docker Engine 28.0.0 以降を推奨（`docker version --format '{{.Server.Version}}'` で確認）
- **コマンド**：`curl`、`bash`、`python3`
- **ポート変更**：環境変数 `LAB_PORT`（既定 `21780`）で変えられます（`.env` ではなくシェルの環境変数で、Compose とスクリプトの両方に渡してください）。

## 修正の内容（4層）

| 層 | 修正したファイル | 修正の中身 |
|---|---|---|
| 1. 設定層（公表された原因） | `db/init.sql` | `demo-towel` の `respondent_view_scope` を `own_response` に。`lab_forms.respondent_view_scope` の既定値を `none` に |
| 2. 表示範囲層 | `app/main.py` | `GET /forms/{slug}/previous` は受付控えでそのフォームの回答者本人を確かめ、`response_id` で本人の行だけを読む。設定が `all_responses` でも他人の行を読まない。受付控えが無い・誤り → `401`、設定 `none` → `403`、`Cache-Control: no-store` |
| 3. 設定変更の点検層 | `app/main.py`・`db/init.sql` | `collects_personal_data` のフォームで `all_responses` への変更を `422 unsafe_scope_for_personal_data` で拒む。アプリの DB ロールの `lab_forms` への UPDATE を `respondent_view_scope`・`updated_at` の2列だけにした |
| 4. 記録層 | `app/main.py`・`db/init.sql` | 表示と設定変更を `lab_audit_events` に記録（`event_kind`・`actor_ref`（`response:<番号>`／`admin:<番号>`）・`decision`・`rows_returned`・`other_rows_returned`・`detail`（設定の値だけ））。`other_rows_returned` は本人の `response_id` で絞った後に数えるため、この実装では常に `0` です（表示範囲のコードが戻されたときの目印で、事後の検知に使う件数ではありません）。アプリの DB ロールは `INSERT` だけ |

アプリの DB ロール `lab_app` に残る権限：`lab_admins` の SELECT、`lab_forms` の SELECT と2列の UPDATE、`lab_responses` の SELECT・INSERT、`lab_audit_events` の INSERT、2つのシーケンスの USAGE。`lab_responses` は本人確認のため全列を読めます（列単位の絞り込みはしていません）。PostgreSQL の既定どおり `pg_catalog` などのシステムカタログは読めます。

## 答え合わせ（`scripts/verify_fixed.sh`）

```bash
docker compose up -d --build
./scripts/verify_fixed.sh
docker compose down -v
```

ready の応答でこのラボの識別子と `hardened-solution` を確かめ、架空の購入者 A・B を実行のたびに違う目印で申し込ませてから、4層を1層ずつ確かめます。期待する HTTP 状態・本文・SQLSTATE（`42501`）を1件ずつ照合し、1件でも違えば終了コード 1 で止まります（Python の `assert` は使っていません）。どの層の修正を1つ戻しても落ちるように作っています。

1. **設定層**：設定が `own_response`、列の既定値が `'none'`、受付控えなしは `401`。設定を `none`（閲覧の停止）にすると B の表示が `403` になり、`own_response` に戻せる
2. **表示範囲層**：A・B はそれぞれ本人の1行だけを見られる（他人と架空6名の申込情報が無い、`no-store` 付き）。誤った受付控えは `401`。DB で設定を `all_responses` に書き換えても B は本人の1行だけ、受付控えなしは `401`
3. **点検層**：`all_responses` への変更は `422`（設定は変わらない）、未知の値は `422`、トークンなしは `401`、`own_response` は `200`。アプリの DB ロールで `collects_personal_data`・`slug` の UPDATE は `42501`、`respondent_view_scope` の UPDATE は通る
4. **記録層**：この実行で送った前の回答の表示7回と設定変更4回（受け付け3回・拒否1回。未知の値の `422` とトークンなしの `401` は記録の対象外）の計11行が順番どおり1対1で記録され、氏名・住所・電話番号・メールアドレス・受付控えの値・管理トークンが入っていない。アプリの DB ロールで記録の SELECT・UPDATE・DELETE は `42501`

途中で落ちたときは、`verify_fixed.sh` が `demo-towel` の設定を開始時の値に戻してから終わります。それでも状態が分からなくなったときは、`docker compose down -v` から始め直してください。

`main` の `scripts/reproduce.sh` をこのブランチの構成に当てると、[1] の「受付控えなしでも全員分が見える」所で終了コード 1 になります（攻撃が成立しない）。

## 関連リンク（Jusnity）

- 解説記事：[前の回答の表示から他の購入者の申込情報が見えた事例とDocker公開ラボ（Jusnity）](https://jusnity.shian.space/blog/previous-response-lab-aichi-selp/)
- 実践演習の例題：[Jusnity の例題一覧](https://jusnity.shian.space/drills/)
- 法人研修・相談：[お問い合わせ（初回相談・見積もり無料）](https://jusnity.shian.space/contact/)
