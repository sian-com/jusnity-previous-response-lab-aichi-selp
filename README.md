# jusnity-previous-response-lab-aichi-selp

2026年6月3日に名古屋市が公表した「[「アジア・アジアパラ競技大会 NAGOYAビジョン PRグッズ販売」受託事業者による個人情報の漏えいについて](https://www.city.nagoya.jp/houdou/3003942/3003945/3004801.html)」で示された構造（管理者側のウェブ画面の設定の誤りで、購入後の画面から他の購入者の申込情報が見えた）を、手元の環境（`127.0.0.1`）だけで再現・修正演習できる非公式の学習用リポジトリです。

解説記事（公式発表の整理・多層対策・AIエージェント修正の実測）：[前の回答の表示から他の購入者の申込情報が見えた事例とDocker公開ラボ（Jusnity）](https://jusnity.shian.space/blog/previous-response-lab-aichi-selp/)

> **重要な注意・利用境界（必ず確認してください）**
>
> - 本教材は株式会社志庵（Jusnity）が作成した**非公式の架空データ教材**です。名古屋市、一般社団法人愛知県セルプセンター、フォームの提供元のいずれとも提携・認定・公式の関係はありません。
> - 公式発表は、使ったフォームの製品名・サービス名、誤った設定項目の名前と中身、閲覧を止めた方法を公表していません。本リポジトリはそれらを推測・再現したものではなく、公表された構造を教材用に創作した小さなアプリ（FastAPI＋PostgreSQL＋Nginx）で置き換えたものです。特定のフォーム製品の挙動を示すものではありません。
> - 第三者が管理するシステムへ検証スクリプトや特殊なリクエストを実行しないでください。実在する個人情報や認証情報を投入しないでください。データはすべて架空です（山田 太郎、東京都サンプル区、`090-0000-00xx`、`@example.invalid`）。
> - 教材用のデモ資格情報（固定の管理トークン `tok_admin_demo`・固定DBパスワード）を含む、意図的に脆弱性のある環境です。インターネットへ公開したり、本番・社内システムへ流用したりしないでください。
> - **隔離条件**：**Docker Engine 28.0.0 以降**を推奨します（28.0.0 未満では `127.0.0.1` にだけ出した公開ポートへ、同じ L2 セグメントの他端末から届く場合があるため、旧版では隔離された演習環境でのみ実行してください）。`main` の「前の回答を表示」は認証なしの GET で全員分の申込情報を返すため、起動中は不審な外部サイトをブラウザで開かないでください。演習を終えたら必ず `docker compose down -v` でコンテナとボリュームを削除してください。

## ブランチ構成（演習用）

| ブランチ | 中身 | 用途 |
|---|---|---|
| `main`（現在） | **脆弱性のある構成のみ** ＋ `scripts/reproduce.sh` | 問題の再現と、人またはAIエージェントによる多層修正の練習（解答なし） |
| `solution` | **多層修正済みの構成** ＋ `scripts/verify_fixed.sh` | 修正後の答え合わせ用（`git checkout solution` で確認） |

## 構成図（`main` ブランチ）

```text
[購入者のブラウザ] ──▶ [Nginx :21780] ──▶ [FastAPI :8000] ──▶ [PostgreSQL]
                        127.0.0.1 だけ       frontend/backend     backend（internal）

 1. POST /forms/demo-towel/responses   申し込み（受付控えの Cookie lab_receipt を受け取る）
 2. GET  /forms/demo-towel/previous    「前の回答を表示」
      └ フォームの設定 respondent_view_scope = all_responses のため、閲覧者を確かめずに
        全購入者の住所・氏名・ふりがな・電話番号・メールアドレス・コメントを返す
 3. GET/PUT /admin/api/forms/demo-towel[/settings]   管理画面の設定（Bearer tok_admin_demo）
      └ 個人情報を集めるフォームでも all_responses をそのまま受け付ける
 4. lab_audit_events   表示・設定変更のどちらも記録されない
```

## 公式発表の事実と教材用に創作した実装の境界

| 公式発表（名古屋市、2026年6月3日）で確認できる事実 | 教材用に創作した実装（実際のシステムの推定・特定ではありません） |
|---|---|
| 原因は「管理者側のウェブ画面設定誤り」（再発防止の節では「管理側のウェブ画面設定ミス」）。購入者が購入後の画面で申込情報を確認すると、本人を含むこれまでの購入者26名分の個人情報を含む申込情報が閲覧可能な状態だった | フォームごとの設定 `respondent_view_scope`（`none`／`own_response`／`all_responses`）を作り、`main` では個人情報を集めるフォーム `demo-towel` を `all_responses` にした。**この設定の仕組みは、公表された【前の回答を表示】という語から作った教材用の仮定です** |
| 購入者から、回答済のフォームから【前の回答を表示】にアクセスしたところ本人以外の個人情報を含む申請状況が表示される、と連絡があった（6月2日14時00分） | `GET /forms/demo-towel/previous` が、`all_responses` のときは閲覧者を確かめずに全行を返す（受付控えの Cookie が無くても返る） |
| 漏えいした項目は、26名分の住所・氏名・ふりがな・電話番号・メールアドレス・購入にあたっての質問・コメント | 申込テーブル `lab_responses` に同じ種類の列を置き、架空の購入者6名を入れた（人数は26名にしていない） |
| 6月2日14時00分に購入者からの連絡で発覚、14時35分に当該ページで閲覧を不可とする処理が完了 | 閲覧を止める操作として、設定を `none` にすると前の回答の表示が止まる（停止の方法は公表されていないため教材用の仮定） |
| 再発防止は受託事業者への指導2点（同じことが起きないよう徹底すること、従事者への指導）。具体的な技術的対策は書かれていない | 教材用に足した関連対策：表示範囲を本人の回答に固定するコード、個人情報フォームで `all_responses` を拒む設定変更時の点検、表示と設定変更の監査記録（`solution` で実装） |
| 外部からの攻撃や不正アクセスの有無、実際に他人の情報を見た人数・回数、ログを調べたかは書かれていない | 公表されていない点は再現していない。`lab_audit_events` は「事後に何回表示されたかを数えられるようにする」ための教材用の記録 |

## 必要環境

- **OS / シェル**：macOS / Linux（Windows は WSL2）
- **Docker / Docker Compose v2**：Docker Engine 28.0.0 以降を推奨（`docker version --format '{{.Server.Version}}'` で確認）
- **コマンド**：`curl`、`bash`、`python3`
- **ポート変更**：環境変数 `LAB_PORT`（既定 `21780`）で変えられます（`.env` ではなくシェルの環境変数で、Compose とスクリプトの両方に渡してください）。

## 演習の手順

### 1. 脆弱性のある構成を起動して問題を再現する

```bash
docker compose up -d --build
./scripts/reproduce.sh
```

`reproduce.sh` は ready の応答でこのラボの識別子（`jusnity-form-previous-lab`）を確かめ、架空の購入者 A・B を実行のたびに違う目印で申し込ませてから、次の4点を1件ずつ確かめます。どれか1つでも期待と違えば終了コード 1 で止まります。

1. 購入者 B の「前の回答を表示」に、購入者 A と架空の6名の申込情報が出る（受付控えが無くても出る）
2. 個人情報を集めるフォームの設定が `all_responses`
3. 管理 API が `all_responses` への変更をそのまま受け付ける
4. 表示・設定変更のどちらも `lab_audit_events` に記録されない

### 2. 4つの観点を修正する

1. **設定層（公表された原因）**：個人情報を集めるフォーム `demo-towel` の `respondent_view_scope` を、回答者に他人の回答を見せない値（`own_response` または `none`）にする。新しく作るフォームの既定値も `none` にする。
2. **表示範囲層**：`GET /forms/{slug}/previous` は、受付控え（Cookie `lab_receipt`）でそのフォームの回答者本人を確かめ、本人の回答だけを返す。設定が `all_responses` に戻されても他人の申込情報を返さない。受付控えが無い・誤っているときは `401`、設定が `none` のときは表示しない。個人情報のページには `Cache-Control: no-store` を付ける。
3. **設定変更の点検層**：`PUT /admin/api/forms/{slug}/settings` で、個人情報を集めるフォームを `all_responses` にする変更を `422` で拒む（`own_response`・`none` への変更は通す）。アプリの DB ロールが `collects_personal_data` を書き換えて点検を外せないようにする。
4. **記録層**：前の回答の表示（許可と拒否の両方）と設定変更（受け付けと拒否の両方）を、氏名・住所・電話番号・メールアドレス・受付控えの値を含めずに `lab_audit_events` へ記録する。アプリの DB ロールは記録を追記だけできるようにする。

### 3. 停止・ブランチ切り替え・答え合わせ

`main` と `solution` は Compose のプロジェクト名を分けています（`jusnity-lab-d109-main`／`jusnity-lab-d109-solution`）。**ブランチを切り替える前に、必ず今のブランチ側で `docker compose down -v` を実行して**ポートとボリュームを解放してください。

自分で `app/main.py` や `db/init.sql` を直した場合、コミットしていない変更があると `git checkout solution` は止まります。切り替える前に、自分の修正を `git stash -u` で退避する（あとで `git checkout main && git stash pop` で戻せます）か、`git switch -c my-fix && git add -A && git commit -m "my fix"` のように自分のブランチにコミットしてください。

```bash
docker compose down -v
git stash -u            # 自分の修正がある場合だけ
git checkout solution
docker compose up -d --build
./scripts/verify_fixed.sh
docker compose down -v
```

自分の修正と答えの違いは、`git diff main solution -- app db`（答えの修正点）と、自分のブランチにコミットした場合は `git diff my-fix solution -- app db`（自分の修正との差）で見比べられます。`verify_fixed.sh` は `solution` の識別子（`hardened-solution`）を確かめるため、自分の修正の採点には使えません。各層の確かめ方は `solution` の README の「答え合わせ」を参考に、`curl` で同じ要求を送って確かめてください。

## 関連リンク（Jusnity）

- 解説記事：[前の回答の表示から他の購入者の申込情報が見えた事例とDocker公開ラボ（Jusnity）](https://jusnity.shian.space/blog/previous-response-lab-aichi-selp/)
- 実践演習の例題：[Jusnity の例題一覧](https://jusnity.shian.space/drills/)
- 法人研修・相談：[お問い合わせ（初回相談・見積もり無料）](https://jusnity.shian.space/contact/)
