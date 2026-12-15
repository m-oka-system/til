# 第 7 章 トラブルシューティング

> ゴール: 「ログが出ない」を 6 つのステップで切り分けられるようにする。
> 当て推量で設定を作り直すのをやめる。

---

## 7-0. まず 90 分待つ

**設定を疑う前に、時計を見てください。**

| 状況 | 判断 |
| --- | --- |
| 診断設定を付けてから 90 分以内 | **正常。まだ待つ** |
| 90 分〜24 時間 | 遅いが異常とは言い切れない |
| 24 時間以上 | **異常。切り分けを開始する** |
| 一度は届いていたのに止まった | 即座に切り分けを開始する |

> [!IMPORTANT]
> 公式は「診断設定を付けてからデータが流れ始めるまで**最大 90 分**」
> 「24 時間出なければ異常」としています。
>
> メトリクスの「最大 10 分」とは桁が違います。
>
> **ここで設定を作り直すのが最悪の手です。** タイマーがリセットされ、
> さらに 90 分待つことになります。しかも
> 「設定を変えたから直った」のか「ただ時間が経ったから出た」のか
> 分からなくなり、学習にもなりません。

待つ間はポーリングさせておけます。

```bash
./scripts/dd-search-logs.sh wait
```

---

## 7-1. 切り分けの順番

**経路の上流から順に、ではなく「いちばん切り分けやすいところ」から始めます。**

```mermaid
flowchart TD
    S["ログが出ない"] --> S1["① Lab 1 の手送りで<br/>Datadog 側が生きているか"]
    S1 -->|届かない| E1["Datadog 側の問題<br/>キー / サイト / ホスト名"]
    S1 -->|届く| S2["② 診断設定は付いているか"]
    S2 -->|付いていない| E2["タグフィルタ /<br/>コントロールプレーン /<br/>権限"]
    S2 -->|付いている| S3["③ Storage にログは来ているか"]
    S3 -->|来ていない| E3["Azure 側の問題<br/>リソースがログを出していない"]
    S3 -->|来ている| S4["④ フォワーダーは動いているか"]
    S4 -->|失敗している| E4["API キー / DD_SITE /<br/>ネットワーク"]
    S4 -->|成功している| S5["⑤ 除外フィルタで<br/>捨てられていないか"]
    S5 -->|捨てられている| E5["インデックスの<br/>除外フィルタ"]
    S5 -->|問題なし| S6["⑥ パイプラインで<br/>形が変わっていないか"]
    S6 --> E6["検索クエリの属性名が<br/>実際と違う"]

    style S1 fill:#dbeafe,stroke:#3b82f6,color:#1e3a5f
    style E1 fill:#fee2e2,stroke:#ef4444,color:#7f1d1d
    style E5 fill:#fef3c7,stroke:#f59e0b,color:#78350f
```

### なぜ ① から始めるのか

> [!IMPORTANT]
> **この教材の Lab 1 は、ここで効きます。**
>
> 「ログが出ない」とき、原因は経路のどこにでもあり得ます。
> Azure → 診断設定 → Storage → フォワーダー → Datadog と段数が多いので、
> 上流から順に見ると時間がかかります。
>
> Lab 1 の `dd-send-log.sh` は**経路の下流 (Datadog 側) だけを単独で検査**できます。
> ここが動けば、残りの切り分けは Azure 側に絞れます。
>
> これが「Lab 1 を Azure 抜きで作った」理由です。

---

## 7-1-2. その前に: 検索の書き方を疑う

> [!WARNING]
> **「届かない」の多くは、検索クエリの誤りです。**
>
> Azure の診断ログは **`message` (本文) が空**で届きます。
> 中身はすべて属性に入るため、**フリーテキスト検索が効きません**。
>
> | クエリ | 結果 |
> | --- | --- |
> | `kv-ddlogs-xxxxxx` (リソース名をそのまま) | **0 件** |
> | `dd_log_forward:true` (タグ) | ヒット |
> | `service:azure` (タグ) | ヒット |
> | `@resource_name:kv-ddlogs-xxxxxx` (属性) | ヒット |
>
> 切り分けを始める前に、**広いクエリで 1 回引いてください**。

```bash
# Azure 由来のログが 1 件でもあるか
./scripts/dd-search-logs.sh query 'service:azure' 180
```

ここで件数が出るなら、経路は生きています。
あとは絞り込み方の問題なので、ステップ①〜④は不要です。

---

## 7-2. ステップ①: Datadog 側が生きているか

```bash
cd "$(git rev-parse --show-toplevel)/datadog/logs"
source scripts/00-env.sh
./scripts/dd-send-log.sh simple
```

### 結果の読み方

| 結果 | 意味 | 次にやること |
| --- | --- | --- |
| `202` + Log Explorer に出る | **Datadog 側は正常** | ステップ② へ |
| `202` だが Log Explorer に出ない | 除外フィルタを疑う | **ステップ⑤** へ飛ぶ |
| `403` | API キーか `DD_SITE` が違う | 下記 |
| `404` | **ホスト名が違う** | 下記 |
| 接続できない | ネットワーク / プロキシ | 下記 |

### `403` が返る場合

```bash
# キーの先頭だけ確認 (全部は出さない)
echo "${DD_API_KEY:0:8}..."
echo "${DD_SITE}"
```

| 疑うこと | 確認方法 |
| --- | --- |
| キーをコピペし損じた | Datadog UI の Organization Settings → API Keys で再確認 |
| キーが無効化された | 同画面でキーの状態を確認 |
| **`DD_SITE` が組織と違う** | ブラウザのアドレスバーと一致しているか |

> [!WARNING]
> **`DD_SITE` 違いは「送れているのに見つからない」になることがあります。**
>
> `datadoghq.com` と `datadoghq.eu` のどちらにも組織を持っている場合、
> 間違ったサイトに送ると**そちらの組織に入ります**。
> 403 も出ないので、いちばん気付きにくい失敗です。

### `404` が返る場合

ホスト名です。

```text
✅ https://http-intake.logs.datadoghq.com/api/v2/logs
❌ https://api.datadoghq.com/api/v2/logs
```

ログの送信先だけホストが違います。スクリプトを使っていれば起きませんが、
自作のフォワーダーを書くときに必ず踏みます。

---

## 7-3. ステップ②: 診断設定は付いているか

```bash
./scripts/az-diag-settings.sh list
```

または直接:

```bash
az monitor diagnostic-settings list \
  --resource "$(terraform -chdir=terraform output -raw key_vault_id)" \
  -o table
```

### 付いていない場合

| 原因 | 確認方法 | 対処 |
| --- | --- | --- |
| **タグフィルタが一致していない** | `./scripts/az-forward-preview.sh` | タグかフィルタを直す |
| コントロールプレーンがまだ回っていない | `./scripts/az-forwarder-show.sh` | 数分〜十数分待つ |
| 選んだサブスクリプションが違う | `az account show` | 転送設定をやり直す |
| `Monitoring Contributor` が無い | 下記 | ロールを付与する |
| リソース種別が対象外 | ― | 別のリソースで試す |

タグフィルタの確認がいちばん多い原因です。

```bash
./scripts/az-forward-preview.sh
```

```text
  (該当なし)

⚠ 1 件も一致していません。このままデプロイするとログは 1 件も来ません。
```

タグの大文字小文字も一致していなければなりません。

```bash
# 実際に付いているタグを見る
az resource list --query '[].{name:name, tags:tags}' -o jsonc
```

### 権限を確認する

```bash
az role assignment list \
  --assignee "$(az ad signed-in-user show --query id -o tsv)" \
  --query '[].{role:roleDefinitionName, scope:scope}' -o table
```

`Monitoring Contributor` (または `Owner` / `Contributor`) が
サブスクリプションスコープに必要です。
これが無いとコントロールプレーンは診断設定を付けられません。

---

## 7-4. ステップ③: Storage にログは来ているか

診断設定は付いているのに届かない ―― ここで Azure 側か Datadog 側かを分けます。

```bash
./scripts/az-forwarder-show.sh
# → ddlogstorage***** の名前を確認

STORAGE="ddlogstorageXXXXXX"

# コンテナ一覧 (insights-logs-<カテゴリ> という名前になる)
az storage container list \
  --account-name "${STORAGE}" \
  --auth-mode login \
  --query '[].name' -o tsv

# blob の件数を数える
az storage blob list \
  --account-name "${STORAGE}" \
  --container-name insights-logs-auditevent \
  --auth-mode login \
  --query 'length(@)'
```

### 来ていない場合 (Azure 側の問題)

| 原因 | 確認 |
| --- | --- |
| **リソースがログを出していない** | そもそも API を叩いたか。`gen-keyvault-audit.sh` を実行したか |
| リージョン不一致 | Storage がリソースと同じリージョンか |
| Storage のファイアウォール | ネットワーク制限がかかっていないか |
| `Reader and Data Access` が無い | `listKeys` が呼べずフォワーダーが読めない |

> [!NOTE]
> **ログが 1 件も発生していないケースが意外に多いです。**
>
> Key Vault を作っただけでは AuditEvent は出ません。
> データプレーン API を叩く必要があります。
>
> ```bash
> ./scripts/gen-keyvault-audit.sh 10
> ```

### 来ている場合 (Datadog 側か転送の問題)

ステップ④ へ進みます。

---

## 7-5. ステップ④: フォワーダーは動いているか

```bash
# ジョブの一覧
az containerapp job list \
  --query '[].{name:name, rg:resourceGroup}' -o table

# 実行履歴
az containerapp job execution list \
  --name "dd-log-forwarder-japaneast" \
  --resource-group "dd-log-forwarding-rg" \
  --query '[0:5].{name:name, status:properties.status, start:properties.startTime}' \
  -o table
```

### 実行が失敗している場合

| 原因 | 確認方法 |
| --- | --- |
| API キーが違う | コントロールプレーンに渡したキーを確認 |
| `DD_SITE` が違う | 同上 |
| Storage の `listKeys` が呼べない | `Reader and Data Access` ロール |
| ネットワーク制限 | Container Apps から外部に出られるか |

ジョブのログを見ます。

```bash
az containerapp job logs show \
  --name "dd-log-forwarder-japaneast" \
  --resource-group "dd-log-forwarding-rg" \
  --container "dd-log-forwarder" \
  --tail 50
```

> [!NOTE]
> リソース名はデプロイによって変わります。
> `az-forwarder-show.sh` の出力で実際の名前を確認してください。

### `az containerapp` が使えない場合

```bash
az extension add --name containerapp
```

---

## 7-6. ステップ⑤: 除外フィルタで捨てられていないか

**ここがログ特有の罠で、いちばん気付きにくいところです。**

> [!IMPORTANT]
> **決定的な見分け方: Live Tail には出るのに検索で出ない**
>
> ```text
> Live Tail  : Intake の直後を流し見する → 除外前なので出る
> 検索        : インデックスを検索する    → 除外後なので出ない
> ```

### 確認手順

1. Datadog UI → **Logs** → **Live Tail** を開く
1. 検索条件を入れて、ログが流れてくるか見る
1. 流れてくるなら、インデックスの設定を確認する

```bash
./scripts/dd-logs-index.sh show
```

```text
--- 除外フィルタ (何をインデックスから落とすか) ---

  有効  サンプリング 90%  noisy-vaultget
      query: @operationName:VaultGet
```

### 対処

一時的に無効化して確認します。

```bash
./scripts/dd-logs-index.sh exclude-toggle 'noisy-vaultget' off
```

> [!WARNING]
> **除外フィルタはログモニターも止めます。**
>
> 「アラートが鳴らない」の原因がこれであることもあります。
> 除外フィルタを入れたあとは、関連するモニターが
> まだ機能するかを必ず確認してください。
>
> 件数だけ残したい場合は Logs to Metrics を使います
> ([Lab 4 手順 4](06-lab4-monitor-cost.md))。

### 日次上限に達していないか

```bash
./scripts/dd-logs-index.sh show
# → 「日次上限」と「上限到達時に破棄」を確認
```

上限に達すると、その日の残りはインデックスされません。
「午前は出ていたのに午後から出ない」はこれが原因のことがあります。

---

## 7-7. ステップ⑥: パイプラインで形が変わっていないか

ログは届いているのに「思った検索で出てこない」ケースです。

### 症状と原因

| 症状 | 原因 | 対処 |
| --- | --- | --- |
| `status` が `info` (青) のまま | status remapper が値を解釈できない | 値を確認。`Success`/`Failure` は標準名ではない |
| `service` が空 | service remapper が効いていない | 自作パイプラインで設定 |
| `@operationName:...` で出ない | **属性のパスが違う** | ログを 1 件開いて実際のパスを確認 |
| 集計の `group by` ができない | **ファセットが無い** | ファセットを作る |
| 時刻がずれている | date remapper が効いていない | `time` 属性を確認 |

### 実際の属性名を確認する

**推測しないこと。** ログを 1 件開いて見るのが確実です。

1. Log Explorer でログを 1 件クリック
1. 属性ツリーを展開する
1. 探している値がどのパスにあるか確認する

```text
@operationName               ← integration pipeline が取り出した場合
@properties.operationName    ← 取り出していない場合
@records.operationName       ← ネストが残っている場合
```

CLI でも生の JSON が見られます。

```bash
./scripts/dd-search-logs.sh recent 60
```

### パイプラインは遡及しない

> [!IMPORTANT]
> **パイプラインを直しても、すでに届いたログは直りません。**
>
> 直した効果を確認するには新しいログを流す必要があります。
>
> ```bash
> ./scripts/gen-keyvault-audit.sh 5
> # 2〜5 分待つ
> ./scripts/dd-search-logs.sh recent 15
> ```
>
> 「直したのに直らない」の大半は、古いログを見ているだけです。

```bash
./scripts/dd-pipeline-show.sh azure
./scripts/dd-pipeline-show.sh order
```

---

## 7-8. よくあるエラーメッセージ

### Datadog 側

| エラー | 原因 | 対処 |
| --- | --- | --- |
| `403 Forbidden` | API キー / アプリケーションキー / `DD_SITE` | キーとサイトの組み合わせを確認 |
| `404 Not Found` | **ホスト名が違う** | `http-intake.logs.` か `api.` か |
| `400 Bad Request` | JSON が壊れている | `jq .` で検証 |
| `413 Payload Too Large` | 5 MB / 1 MB / 1,000 件を超えた | 分割して送る |
| `429 Too Many Requests` | レート制限 | リトライ間隔を空ける |

### Azure 側

| エラー | 原因 | 対処 |
| --- | --- | --- |
| `AuthorizationFailed` | ロールが足りない | [1-6](01-prerequisites.md) の 5 つのロール |
| `The subscription is not registered to use namespace 'Microsoft.App'` | Container Apps のプロバイダー未登録 | `az provider register --namespace Microsoft.App` |
| `az: 'containerapp' is not in the ... command group` | 拡張が未インストール | `az extension add --name containerapp` |
| `Cannot have more than 5 diagnostic settings` | **診断設定の上限** | 不要な設定を削除 |
| Cloud Shell で権限不足 | 管理グループの権限が必要な ARM 経路を選んだ | Cloud Shell 経路に切り替える |

### Terraform

| エラー | 原因 | 対処 |
| --- | --- | --- |
| `A resource with the ID ... already exists` | 論理削除された Key Vault が残っている | `az keyvault purge --name <名前>` |
| `PrincipalNotFound` | Entra ID のレプリケーション遅延 | 数分待って再実行 |
| プラグインの起動に失敗 | サンドボックスやセキュリティソフト | 制限を確認 |

---

## 7-9. 症状別の逆引き表

| 症状 | 真っ先に疑うもの | 確認コマンド | 参照 |
| --- | --- | --- | --- |
| ログが 1 件も来ない (設定直後) | **時間** | ― | [7-0](#7-0-まず-90-分待つ) |
| **検索しても 0 件** | **フリーテキスト検索を使っている** | `./scripts/dd-search-logs.sh query 'service:azure' 180` | [7-1-2](#7-1-2-その前に-検索の書き方を疑う) |
| ログが 1 件も来ない (24h 超) | Datadog 側か Azure 側かの切り分け | `./scripts/dd-send-log.sh simple` | [7-2](#7-2-ステップ①-datadog-側が生きているか) |
| 診断設定が付かない | **タグフィルタ** | `./scripts/az-forward-preview.sh` | [7-3](#7-3-ステップ②-診断設定は付いているか) |
| 特定のリソースだけ来ない | そのリソースのタグ | `az resource list --query '[].{name:name, tags:tags}'` | [7-3](#7-3-ステップ②-診断設定は付いているか) |
| 一度は来たのに止まった | 日次上限 / フォワーダーの失敗 | `./scripts/dd-logs-index.sh show` | [7-6](#7-6-ステップ⑤-除外フィルタで捨てられていないか) |
| **Live Tail に出るのに検索で出ない** | **除外フィルタ** | `./scripts/dd-logs-index.sh show` | [7-6](#7-6-ステップ⑤-除外フィルタで捨てられていないか) |
| `status` が `info` のまま | status remapper | `./scripts/dd-pipeline-show.sh azure` | [7-7](#7-7-ステップ⑥-パイプラインで形が変わっていないか) |
| 属性で検索しても出ない | 属性のパス | ログを 1 件開く | [7-7](#7-7-ステップ⑥-パイプラインで形が変わっていないか) |
| 集計の group by ができない | ファセットが無い | Log Explorer の左メニュー | [Lab 3 手順 5](05-lab3-pipeline.md) |
| モニターが鳴らない | 除外フィルタ / 属性名 | `./scripts/dd-logs-index.sh show` | [Lab 4 手順 3](06-lab4-monitor-cost.md) |
| **請求が想定より高い** | **診断設定の範囲** | `./scripts/az-diag-settings.sh list-all` | [Lab 4 手順 5](06-lab4-monitor-cost.md) |
| 404 や 500 が info 扱い | `Result` を status にしている | `./scripts/dd-pipeline-show.sh azure` | [Lab 3 手順 6](05-lab3-pipeline.md) |

---

## 7-10. 全部確認したのに出ないとき

### 最終手段: 再デプロイ

```bash
# 1. アンインストール (Cloud Shell の Bash モードで)
wget https://ddazurelfo.blob.core.windows.net/uninstall/uninstall.py
python uninstall.py

# 2. 診断設定の消え残りを確認して消す
./scripts/az-diag-settings.sh list
./scripts/az-diag-settings.sh delete

# 3. 改めてデプロイ前の確認をする
./scripts/az-forward-preview.sh

# 4. Datadog UI から再セットアップ
```

> [!WARNING]
> **再デプロイすると 90 分の待ち時間がまたリセットされます。**
> ステップ①〜⑥を全部確認してから最後の手段として使ってください。

### 情報を集めて問い合わせる

```bash
# 構成の情報をまとめて取る
./scripts/az-forwarder-show.sh > /tmp/dd-forwarder.txt
./scripts/az-diag-settings.sh list >> /tmp/dd-forwarder.txt
./scripts/dd-logs-index.sh show >> /tmp/dd-forwarder.txt
./scripts/dd-pipeline-show.sh >> /tmp/dd-forwarder.txt
```

> [!NOTE]
> ファイルに API キーが含まれていないか確認してから共有してください。
> 上記のスクリプトはキーを出力しませんが、念のため。

---

## 7-11. この章の確認クイズ

1. 診断設定を付けて 30 分ログが来ません。まず何をすべきですか？
1. 切り分けを「経路の上流から」ではなく Lab 1 の手送りから始める理由は何ですか？
1. Live Tail には出るのに検索で出てきません。何が起きていますか？
1. `404` が返るとき、何を疑いますか？
1. パイプラインを直したのに表示が変わりません。考えられる理由は何ですか？

<details>
<summary>答え</summary>

1. 待ちます。公式では初動は最大 90 分です。ここで設定を作り直すと
   タイマーがリセットされ、しかも何が効いたのか分からなくなります。
1. Lab 1 の手送りは**経路の下流 (Datadog 側) だけを単独で検査**できるためです。
   ここが動けば残りの切り分けを Azure 側に絞れます。段数の多い経路を
   上流から順に見るより速く原因に到達できます。
1. 除外フィルタに一致しています。Live Tail は Intake の直後 (除外前) を見て、
   検索はインデックス (除外後) を見るためです。
1. ホスト名です。ログの送信先は `http-intake.logs.<DD_SITE>` で、
   `api.<DD_SITE>` に送ると 404 になります。
1. 古いログを見ている可能性が高いです。パイプラインは取り込み時に
   1 回だけ走り、過去のログには遡及しません。新しいログを流して確認します。

</details>

---

前 ← [Lab 4: ログの監視とコストを制御する](06-lab4-monitor-cost.md) ／
次 → [第 8 章 後片付け](08-cleanup.md)
