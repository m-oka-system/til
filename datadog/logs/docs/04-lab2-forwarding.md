# Lab 2: Azure の本物のログを Datadog に流す

> ゴール: Azure Key Vault の AuditEvent が Datadog の Log Explorer に現れるまでを通す。
> そのとき Azure 側に何が建ち、誰が診断設定を付けたのかを自分の目で確認する。
>
> 前提: [Lab 1](03-lab1-http-intake.md) が完了していること。
> Azure サブスクリプションと [第 1 章 1-6](01-prerequisites.md) の 5 つのロールが必要。
>
> 所要時間: 50 分 (うち待ち時間 20 分以上)

---

## この Lab で作るもの

**誰が何を作るか**を線で区別して見てください。ここが Lab 2 の主題です。

```text
 ┌─────────────────────────────────────────────────────────────┐
 │ Azure サブスクリプション                                      │
 │                                                             │
 │  ╔═══════════════════════╗   ← 自分が Terraform で作る        │
 │  ║ rg-ddlogs-datadog-logs ║                                 │
 │  ║  Key Vault             ║                                 │
 │  ║   tags:                ║                                 │
 │  ║     dd_log_forward=true║ ← これが転送対象の判定材料        │
 │  ╚═══════════╤═══════════╝                                 │
 │              │                                              │
 │       ┌──────┴────────┐  ← Datadog が自動で付ける (!)        │
 │       │ 診断設定       │                                     │
 │       └──────┬────────┘                                     │
 │              ↓                                              │
 │  ┌───────────────────────────────────────┐                  │
 │  │ Datadog が自動で作る                    │                  │
 │  │                                       │                  │
 │  │  ddlogstorage*****  (一次置き場)        │                  │
 │  │       ↑ 読む                            │                  │
 │  │  Container Apps jobs                   │                  │
 │  │    - コントロールプレーン (診断設定を付ける)│                  │
 │  │    - フォワーダー (リージョンごと)        │                  │
 │  └───────────────┬───────────────────────┘                  │
 └──────────────────┼──────────────────────────────────────────┘
                    │ API キーで push
                    ▼
              Datadog (Log Explorer)
```

> [!IMPORTANT]
> **自分の Terraform には診断設定を 1 行も書きません。**
> `terraform/main.tf` を開いて確認してください。
> `azurerm_monitor_diagnostic_setting` は存在しません。
>
> それでも診断設定が付きます。付けるのは Datadog のコントロールプレーンです。
> これが Automated Log Forwarding の正体で、
> 手順 4 で実際に確認します。

---

## 手順 1. ログを出す Azure リソースを作る

```bash
cd "$(git rev-parse --show-toplevel)/datadog/logs/terraform"

cp terraform.tfvars.example terraform.tfvars
# → subscription_id を埋める
```

`terraform.tfvars` で確認すべきは 3 つです。

```hcl
subscription_id = "（あなたのサブスクリプション ID）"
prefix          = "ddlogs"          # メトリクス教材は ddstudy なので衝突しない

log_forward_tag_key   = "dd_log_forward"   # ← 手順 2 の主役
log_forward_tag_value = "true"
```

> [!NOTE]
> **OIDC の issuer / subject を入れる欄はありません。**
> メトリクス教材から来た人は探してしまうところですが、
> ログ収集にアプリ登録は不要です ([第 0 章 0-2](00-overview.md))。

適用します。

```bash
terraform init
terraform plan
```

`plan` の出力で次を確認してください。

| 確認すること | なぜ |
| --- | --- |
| 作られるのは **5 つ** (RG / Key Vault / ロール割り当て / random / data) | 診断設定も Storage も Container Apps も**含まれない** |
| `azurerm_monitor_diagnostic_setting` が**出てこない** | Datadog が付けるので Terraform では書かない |
| `azuread_application` が**出てこない** | ログにアプリ登録は不要 |
| Key Vault の `tags` に `dd_log_forward = "true"` がある | 転送対象の判定材料 |

```bash
terraform apply
```

適用後、**Datadog UI に貼る文字列**を取り出します。

```bash
terraform output -raw datadog_log_forwarding_tag_filter
# → dd_log_forward:true
```

---

## 手順 2. ⚠ 先に転送対象を確認する

**この Lab でいちばん重要な手順です。先に進まないでください。**

> [!WARNING]
> **Automated Log Forwarding はサブスクリプション全体を舐めます。**
>
> コントロールプレーンは「選んだサブスクリプションのリソースを discover して
> 診断設定を自動で付ける」仕組みです。**リソースグループ単位では絞れません。**
> 制御手段は**タグフィルタだけ**です。
>
> タグフィルタを空欄にしてデプロイすると、このサブスクリプションにある
> 無関係なリソース ―― 他案件、本番環境、メトリクス教材のリソース ――
> にも診断設定が付き、そこから出るログがすべて取り込み課金の対象になります。
>
> **教材の最初の体験が「請求が増える」になってはいけません。**

### フィルタ無しだと何件になるかを見る

```bash
cd "$(git rev-parse --show-toplevel)/datadog/logs"
./scripts/az-forward-preview.sh all
```

```text
⚠ フィルタ無し (= タグフィルタを空欄にした場合) の想定結果

  このサブスクリプションのリソース総数: 47 件

  種別ごとの内訳 (多い順):

       12  Microsoft.Storage/storageAccounts
        8  Microsoft.Web/sites
        6  Microsoft.KeyVault/vaults
      ...
```

**この一覧に、ログを出してほしくないものが含まれていないか確認してください。**
含まれているならタグフィルタは必須です。

### タグフィルタで何件になるかを見る

```bash
./scripts/az-forward-preview.sh
```

```text
=== 転送対象の事前確認 ===

  サブスクリプション : My Subscription
  タグフィルタ       : dd_log_forward:true

--- このフィルタに一致するリソース ---

  japaneast  rg-ddlogs-datadog-logs  Microsoft.KeyVault/vaults  kv-ddlogs-abc123

  一致: 1 件 / サブスクリプション全体 47 件

--- リージョンの内訳 (フォワーダーはリージョンごとに建ちます) ---

        1 件  japaneast

--- メトリクス教材のリソースを巻き込んでいないか ---

  ✅ 含まれていません。
```

**1 件だけ**になっていることを確認します。

### タグフィルタの構文

| 書き方 | 意味 |
| --- | --- |
| `dd_log_forward:true` | このタグを持つものだけ |
| `env:prod,env:staging` | **OR** (どちらかに一致すれば対象) |
| `instance-type:c1.*` | ワイルドカード (`*` と `?` が使える) |
| `!plan_tier:basic` | **除外**。除外が優先される |

> [!IMPORTANT]
> **カンマは OR です。AND ではありません。**
>
> Log Explorer の検索クエリでカンマや空白を使うと AND になるので、
> **意味が逆**になります。ここは混同しやすい点です。
>
> ```text
> 転送のタグフィルタ : env:prod,env:staging  → prod または staging
> ログの検索クエリ   : env:prod env:staging  → prod かつ staging (0 件になる)
> ```

### なぜ `datadog:true` を使わないのか

既定値が `dd_log_forward` になっているのは意図的です。

メトリクス教材は App Service Plan に `datadog = "true"` タグを付けています
(タグによる収集範囲の絞り込みを学ぶため)。
ログのタグフィルタに `datadog:true` を指定すると、
**メトリクス教材のリソースまで転送対象に巻き込みます**。

`az-forward-preview.sh` はこの巻き込みを検出して警告するようにしてあります。

**「どのタグで絞るかを決めること自体が設計作業である」** ――
これが手順 2 で伝えたいことです。

---

## 手順 3. Datadog UI から転送をセットアップする

対象が意図したものだけだと確認できたら、進みます。

### 操作手順

1. Datadog UI → **Integrations** → **Microsoft Azure**
   (<https://app.datadoghq.com/integrations/azure>)
1. **[Configure Log Forwarding]** をクリック
1. 新規デプロイか既存の更新かを選ぶ → 新規
1. **サブスクリプションを選ぶ**
1. ⚠ **タグフィルタに次を入力する (空欄のまま進まない)**

   ```text
   dd_log_forward:true
   ```

1. 表示されたコマンドをコピーする
1. **Azure Cloud Shell** を開いて (Bash モード) 貼り付けて実行する

> [!NOTE]
> **UI の文言が変わっている場合**
>
> Datadog の UI は変わります。見つからないときは次のキーワードで探してください。
>
> - `Configure Log Forwarding`
> - `Log Forwarding`
> - `Automated Log Forwarding`
>
> 作られるリソースの名前 (`ddlogstorage` で始まる Storage) は
> 変わりにくいので、確認の手がかりになります。

### ARM テンプレート経路もある

Datadog UI は ARM テンプレートへのリンクも提示します。
Azure Portal で実行する経路です。

> [!WARNING]
> **ARM テンプレート経路は管理グループの権限を要求します。**
> 個人の学習用サブスクリプションでは持っていないことが多いので、
> この教材は Cloud Shell 経路を本線にしています。
> 権限エラーが出たら Cloud Shell 経路に切り替えてください。

### コントロールプレーンの種類

> [!NOTE]
> **2026 年 8 月 3 日以降の新規デプロイは Azure Container Apps jobs で動きます。**
>
> それより前に作ったデプロイは Azure Functions のコントロールプレーンのままで、
> 更新しても自動では変わりません (移行スクリプトが別にあります)。
>
> ログの転送自体はどちらでも同じように動くので、
> 学習上は気にしなくて構いません。
> ただし `az` で確認するときに探す場所が変わります。

---

## 手順 4. 何が作られたかを az で確認する

**ここが Lab 2 の核心です。**

```bash
./scripts/az-forwarder-show.sh
```

```text
--- 1. フォワーダー用の Storage Account ---

  japaneast  dd-log-forwarding-rg  ddlogstorageabc123

--- 2. Container Apps jobs (コントロールプレーン + フォワーダー) ---

  japaneast  dd-log-forwarding-rg  Schedule  dd-log-forwarder-control-plane
  japaneast  dd-log-forwarding-rg  Event     dd-log-forwarder-japaneast

  件数: 2

--- 3. Key Vault に付いた診断設定 ---

  名前: datadog-log-forwarding
    転送先 Storage : ddlogstorageabc123
    有効なカテゴリ : AuditEvent, AzurePolicyEvaluationDetails
    メトリクスも送る: いいえ

  件数: 1 件 (1 リソースあたりの上限は 5 件)
```

### ここで立ち止まって考えてほしいこと

| 事実 | 意味 |
| --- | --- |
| 診断設定が**付いている** | 自分の Terraform には書いていない |
| 付けたのは**コントロールプレーン** | Container Apps jobs が定期実行で discover している |
| 転送先は **Storage Account** | Event Hub ではない。公式が「コストのため」と明記 |
| フォワーダーが**リージョンごと**に建つ | リージョンを散らすと固定費が増える |
| 診断設定の上限は **5 件** | IaC と自動化が競合すると上限に当たる |

> [!NOTE]
> **診断設定がまだ付いていない場合**
>
> コントロールプレーンは定期実行なので、デプロイ直後は付いていません。
> 数分〜十数分待ってから再実行してください。
>
> いつまでも付かない場合に疑うこと:
>
> 1. タグフィルタが Key Vault のタグと一致していない
>    → `./scripts/az-forward-preview.sh` で確認
> 1. 選んだサブスクリプションが違う
> 1. `Monitoring Contributor` ロールが足りず、診断設定を付けられない

---

## 手順 5. AuditEvent を発生させる

Key Vault のデータプレーン API を叩きます。

```bash
./scripts/gen-keyvault-audit.sh 10
```

```text
=== 成功する AuditEvent を発生させます ===

  Key Vault : kv-ddlogs-abc123
  周回数     : 10 (1 周で 4 コール = 合計 40 レコード)

  叩く API (すべて読み取りのみ。中身は一切変更しません):
    az keyvault secret list        -> operationName: SecretList
    az keyvault key list           -> operationName: KeyList
    az keyvault certificate list   -> operationName: CertificateList
    az keyvault show               -> operationName: VaultGet
```

### 対応関係を押さえる

```text
az keyvault secret list  →  AuditEvent 1 レコード  →  operationName: "SecretList"
```

**API コール 1 回 = ログ 1 レコード**です。この素直さが Key Vault を選んだ理由です。
「何件のログが出るか」を完全に制御できるので、
[第 2 章 2-7](02-log-anatomy.md) の試算をそのまま検算できます。

```text
40 レコード x 2 KB = 約 80 KB
```

取り込み課金は実質ゼロです。

---

## 手順 6. 待つ

**ここで焦らないことがこの Lab の最大の関門です。**

### 遅延の積み上げ

| 経路 | 遅延 |
| --- | --- |
| Key Vault → 診断設定 | 数秒〜数分 |
| 診断設定 → Storage Account | 数分 |
| Storage Account → フォワーダー | フォワーダーの実行間隔 |
| フォワーダー → Datadog | 数秒 |
| **初回合計 (公式)** | **最大 90 分** |
| 2 回目以降 | 2〜5 分程度 |

> [!IMPORTANT]
> **公式は「診断設定を付けてからデータが流れ始めるまで最大 90 分」
> 「24 時間出なければ異常」としています。**
>
> メトリクスの「最大 10 分」とは桁が違います。
> ここで設定ミスを疑って設定を作り直すと、タイマーがリセットされて
> さらに待つことになります。
>
> **まず待ってください。**

ポーリングで待てます。

```bash
./scripts/dd-search-logs.sh wait
```

```text
ℹ ログが届くまでポーリングします。
  クエリ   : kv-ddlogs-abc123
  間隔     : 60 秒 x 最大 30 回 (30 分)

  ⚠ 診断設定の初動は公式で最大 90 分です。
    ここで見つからなくても、まだ異常とは言えません。

   12 /  30  → 5 件 見つかりました
```

待っている間に [第 2 章](02-log-anatomy.md) を読み返すか、
Lab 1 で送った「素の Azure 形式ログ」を眺めておくと、
次の手順の比較が効きます。

---

## 手順 7. Log Explorer で確認する

### まずフリーテキストで探す

```bash
./scripts/dd-search-logs.sh recent 60
```

GUI なら Log Explorer の検索窓に Key Vault 名をそのまま入れます。

```text
kv-ddlogs-abc123
```

> [!NOTE]
> **なぜ属性指定 (`@resourceId:...`) で検索しないのか**
>
> 理由が 2 つあります。
>
> 1. 属性で絞り込むには**ファセット**が必要です。それを作るのは Lab 3 です
> 1. Azure の `resourceId` は**大文字**で入ります
>    (`/SUBSCRIPTIONS/.../MICROSOFT.KEYVAULT/VAULTS/KV-...`)。
>    小文字で完全一致を狙うと空振りします
>
> Lab 2 の段階では「とにかく届いているか」を確かめたいので、
> 属性に依存しないフリーテキスト検索を使います。

### 1 件開いて生スキーマと見比べる

ログを 1 件クリックして、属性ツリーを展開してください。
[第 2 章 2-5](02-log-anatomy.md) の生 JSON と見比べます。

確認すべきは次の点です。

| 確認すること | Lab 1 の「素の状態」 | Lab 2 の本物 |
| --- | --- | --- |
| `status` | 空 | **値が入っている** |
| `service` | 空 | **値が入っている** |
| `source` | `til-lab-azure-raw` | **`azure.*` 系の値** |
| `operationName` | `records[]` の下に埋没 | **属性として取り出されている** |
| リソース系のタグ | なし | **付いている** |

> [!NOTE]
> **`source` の実際の値と属性のパスは、ここで自分の目で確認してください。**
>
> Datadog の integration pipeline の実装によって、
> `azure.keyvault` なのか別の値なのか、
> `@operationName` なのか `@properties.operationName` なのかが変わります。
>
> Log Explorer の左メニューの **Facet** 欄を見るか、
> ログを 1 件開いて属性ツリーを展開するのが確実です。
>
> **ここで確認した値を Lab 3 と Lab 4 で使います。** メモしておいてください。
>
> この教材のスクリプト (`dd-create-log-monitor.sh` など) は
> `@resultType` を前提に書いていますが、違っていたら直してください。
> その場所はスクリプトのコメントに書いてあります。

### 整形したのは誰か

```text
Azure のフォワーダー  →  ログを「そのまま」送る
Datadog のパイプライン →  resultType → status、resourceId → service に変換
```

**整形は Datadog 側の仕事です。** Lab 1 手順 6 の「素の状態」と比べると、
この違いが実感できます。Lab 3 でこのパイプラインの中身を読みます。

---

## 手順 8. 比較: 自分で診断設定を書くとどうなるか

ここは **`plan` を読むだけ**でも目的を達成できます。`apply` は任意です。

```bash
cd terraform
mv lab2-manual-diag.tf.disabled lab2-manual-diag.tf
terraform plan
```

### plan で何が増えるか

| 追加されるもの | 役割 |
| --- | --- |
| `azurerm_storage_account.manual_diag` | 手書き診断設定の転送先 (Datadog は読まない) |
| `azurerm_monitor_diagnostic_setting.manual_keyvault` | **2 つ目の診断設定** |

### apply すると何が起きるか

```text
 Key Vault
   ├─ 診断設定①「datadog-log-forwarding」→ ddlogstorage*****  → Datadog が読む
   └─ 診断設定②「manual-to-storage」    → stddlogsmanual***** → 誰も読まない
```

| 影響 | 結果 |
| --- | --- |
| 同じログが**2 つの Storage に二重に書かれる** | Azure 側のエクスポート料金と Storage 料金が**二重** |
| Datadog の取り込みは | **2 倍にならない** (Datadog は自分が付けた設定の Storage だけ読む) |
| 診断設定の数 | 2 / 5 (上限に 1 歩近づく) |

> [!IMPORTANT]
> **ここが実務の論点です。**
>
> IaC で全部管理する vs マネージドな自動化に任せる、という典型的なトレードオフです。
>
> | | Terraform で明示する | Automated Log Forwarding に任せる |
> | --- | --- | --- |
> | 構成がコードに残る | ✅ | ❌ |
> | レビューできる | ✅ | ❌ |
> | カテゴリを細かく選べる | ✅ | ❌ (Datadog が決める) |
> | リソース追加に自動追従 | ❌ (書き忘れると収集漏れ) | ✅ |
> | 対象の制御 | 自由 | **タグフィルタだけ** |
>
> どちらを選んでもよいですが、**両方が同じリソースを触る状態は避けること**。
> これが手順 8 で伝えたい唯一のことです。
>
> 名前を揃えてしまうともっと悪いことが起きます。
> Datadog が付けた診断設定と同じ名前で Terraform が設定を作ると、
> **既存の設定を上書きして Datadog へのログ転送を自分で壊します**。
> `lab2-manual-diag.tf.disabled` のコメントに注意書きを入れてあります。

元に戻します。

```bash
mv lab2-manual-diag.tf lab2-manual-diag.tf.disabled
# apply していた場合は先に destroy する
```

---

## 手順 9. 振り返り

### Datadog がやってくれていること

```text
① 診断設定の自動付与
     サブスクリプションのリソースを discover して、
     タグフィルタに一致するものに診断設定を付ける

② Storage からの吸い出しと転送
     Storage Account の blob を読んで Datadog に push する

③ (おまけ) 整形
     これは Azure 側ではなく Datadog 側の integration pipeline
```

### 自分がやったこと

```text
① ログを出すリソースを作った (Terraform)
② 転送対象をタグで決めた           ← ここが設計作業
③ 転送をデプロイした (Cloud Shell)
```

②が本質です。Automated Log Forwarding はサブスクリプション単位でしか
絞れないので、**タグ設計がそのまま課金の制御になります**。

### メトリクスとの対比

| | メトリクス | ログ |
| --- | --- | --- |
| Azure 側の有効化 | 不要 | **診断設定が必須** |
| 誰が設定するか | ― | **Datadog のコントロールプレーン** |
| 対象の絞り方 | ロールのスコープ / プロバイダー / タグ | **サブスクリプション + タグのみ** |
| 初動の遅延 | 最大 10 分 | **最大 90 分** |
| 消し忘れの対象 | アプリ登録、ロール割り当て | **診断設定、Storage、Container Apps** |

### ここで中断する場合

> [!WARNING]
> **Lab 2 を完了した時点で、課金が発生し続けています。**
>
> 日をまたぐ場合は、[第 8 章](08-cleanup.md) で片付けるか、
> 少なくとも診断設定を外しておいてください。
>
> ```bash
> ./scripts/az-diag-settings.sh list
> ```
>
> Key Vault の AuditEvent だけなら量は微々たるものですが、
> **診断設定が付いたまま忘れる習慣をつけないこと**が
> この教材でいちばん伝えたい実務感覚です。

---

## Lab 2 の確認クイズ

1. 診断設定を付けたのは誰ですか？ 自分の Terraform には書いていないのに、どうして付いたのですか？
1. タグフィルタを設定しないと何が起きますか？
1. フォワーダーの Storage Account (`ddlogstorage*`) と、ログの最終的な保管先はどう違いますか？
1. 診断設定を付けてから 30 分ログが来ません。異常ですか？
1. Terraform で同じ Key Vault に 2 つ目の診断設定を書いたら、Datadog 側のログは 2 倍になりますか？
1. 転送のタグフィルタで `env:prod,env:staging` と書くと、どういう意味になりますか？

<details>
<summary>答え</summary>

1. Datadog のコントロールプレーン (Azure Container Apps jobs) です。
   選んだサブスクリプションのリソースを定期的に discover し、
   タグフィルタに一致するものに診断設定を付けていきます。
1. サブスクリプション内の対応するリソースすべてに診断設定が付きます。
   他案件や本番環境のログまで取り込まれ、意図しない課金が発生します。
   Automated Log Forwarding はリソースグループ単位では絞れないので、
   タグフィルタが唯一の防壁です。
1. `ddlogstorage*` は**一次置き場**です。診断設定からログが書き込まれ、
   フォワーダーが読んで Datadog に送るための中継地点にすぎません。
   最終的な保管先は Datadog のインデックスです。
   (なお長期保管のためのアーカイブ先は別の Storage で、Lab 4 の読み物で扱います)
1. 異常ではありません。公式では初動は**最大 90 分**で、
   24 時間出なければ異常と判断します。ここで設定を作り直すと
   タイマーがリセットされてさらに待つことになります。
1. 2 倍になりません。Datadog は自分が付けた診断設定の Storage だけを読みます。
   ただし Azure 側では同じログが 2 つの Storage に書かれるので、
   **エクスポート料金と Storage 料金は二重**になります。
1. **「prod または staging」** です。転送のタグフィルタのカンマは **OR** です。
   ログの検索クエリでは空白やカンマが AND になるので、意味が逆になります。

</details>

---

前 ← [Lab 1: HTTP Logs Intake でログを 1 本送る](03-lab1-http-intake.md) ／
次 → [Lab 3: パイプラインでログを使える形にする](05-lab3-pipeline.md)
