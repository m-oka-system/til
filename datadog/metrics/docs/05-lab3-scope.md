# Lab 3: 収集範囲とコストを制御する

> ゴール: 「全部勝手に集まる」状態から「必要なものだけ集める」状態に変える方法を身につける。
> Datadog 側の課金の考え方も整理する。
>
> 前提: [Lab 2](04-lab2-paas.md) まで完了していること
>
> 所要時間: 25 分

---

## 3-0. なぜ絞り込みが必要なのか

Lab 2 で見たとおり、インテグレーションは**サブスクリプション全体を自動で収集します**。
学習用サブスクリプションなら問題ありませんが、実務では次の問題が起きます。

| 問題 | 内容 |
| --- | --- |
| Datadog の課金 | VM や App Service Plan のノードが課金ホストとしてカウントされる |
| カスタムメトリクスの課金 | Application Insights のカスタムメトリクスを取り込むと従量課金が発生しうる |
| Azure Monitor の API コスト | 同じサブスクリプションを複数のアプリ登録で監視すると、重複したアクセスが発生して Azure Monitor の利用料が増えることがある |
| ノイズ | 使っていないリソースのメトリクスで検索結果が埋まる |

つまり「収集範囲の設計」は、**コストとノイズの両方を決める重要な設定**です。

---

## 3-1. 絞り込みの 4 つの手段

Datadog の Azure インテグレーションには、効き方の違う 4 つのレバーがあります。

| # | 手段 | 粒度 | 何に効くか |
| --- | --- | --- | --- |
| 1 | **ロール割り当てのスコープ** | サブスクリプション / リソースグループ | **Azure 側で物理的に見せない。最も強力** |
| 2 | **`resource_provider_configs`** | リソースプロバイダー (Microsoft.KeyVault など) | サービス種別ごとに収集を ON/OFF |
| 3 | **`app_service_plan_filters` / `container_app_filters`** | Azure タグ | App Service Plan / Container Apps をタグで絞る |
| 4 | **`host_filters`** | Azure タグ | VM をタグで絞る |

この Lab では 1・2・3 を扱います (4 は VM 用なので今回は対象外)。

> **クエリのタグフィルタ (`{resource_group:...}`) はこの 4 つに含まれません。**
> あれは「集めたあとの**表示**を絞る」もので、収集量も課金も減りません。
> 書き方は [Lab 1 の「タグで絞り込む・分解する」](03-lab1-keyvault.md) にまとめてあります。
> この Lab で扱うのは、**集める量そのものを減らす**手段です。

---

## 3-2. 手段 1: ロール割り当てのスコープを絞る (一番強い)

Terraform の `datadog-identity.tf` では、サブスクリプション全体に付けています。

```hcl
resource "azurerm_role_assignment" "datadog_monitoring_reader" {
  scope                = data.azurerm_subscription.current.id   # ← サブスクリプション全体
  role_definition_name = "Monitoring Reader"
  ...
}
```

これをリソースグループに変えると、**そのリソースグループ以外は Datadog から完全に見えなくなります。**

```hcl
resource "azurerm_role_assignment" "datadog_monitoring_reader" {
  scope                = azurerm_resource_group.study.id        # ← リソースグループだけ
  role_definition_name = "Monitoring Reader"
  ...
}
```

### どちらを選ぶか

| スコープ | 長所 | 短所 |
| --- | --- | --- |
| サブスクリプション | 新しいリソースグループを作っても自動で監視対象になる | 意図しないリソースも集まる。`*/read` の範囲が広い |
| リソースグループ | 権限が最小。見せたいものだけ見せられる | 新しいリソースグループを作るたびにロール割り当てが必要 |

実務では「監視対象のリソースグループだけに付ける」ほうが
最小権限の原則に沿いますが、運用の手間とのトレードオフです。

> **この Lab では変更しなくて構いません。**
> 試したい場合は上の 1 行を書き換えて `terraform apply` すると、
> 数分後に他のリソースのメトリクスが止まります
> (`azure.*.count` も含めて消えます)。戻すときは元の 1 行に戻して再 apply。

---

## 3-3. 手段 2: リソースプロバイダー単位で絞る

これが Datadog 側 (CLI / GUI) で行う制御です。2 つのフィールドを組み合わせます。

| フィールド | 意味 |
| --- | --- |
| `metrics_enabled_default` | **`resource_provider_configs` に書いていないプロバイダー**をどう扱うか。`true` = 集める / `false` = 集めない |
| `resource_provider_configs` | プロバイダーごとの明示設定の配列 |

### 「Key Vault だけ集める」設定にしてみる

```bash
cd "$(git rev-parse --show-toplevel)/datadog/metrics"
source scripts/00-env.sh
./scripts/dd-azure-scope.sh narrow
```

送信される内容はこうです。

```json
{
  "tenant_name": "...",
  "client_id": "...",
  "secretless_auth_enabled": true,
  "metrics_enabled": true,
  "metrics_enabled_default": false,
  "resource_provider_configs": [
    { "namespace": "Microsoft.KeyVault", "metrics_enabled": true }
  ],
  ...
}
```

読み方:

```text
metrics_enabled_default: false   → 明示していないプロバイダーは全部収集しない
resource_provider_configs        → Microsoft.KeyVault だけ例外的に収集する
```

結果として **Key Vault 以外のメトリクスが止まります**。

> ⚠ **PUT は「置き換え」です**
>
> `PUT /api/v1/integration/azure` は設定全体を置き換えます。
> リクエストに含めなかったフィールドは既定値に戻ります。
> だから `dd-azure-scope.sh` は、変えたい項目だけでなく
> `secretless_auth_enabled` なども毎回すべて送っています。
>
> **ここを省略すると `secretless_auth_enabled` が false に戻って認証が壊れます。**
> 設定変更系の API では「全部送る」が基本です。

### 確認する

```bash
./scripts/dd-azure-list.sh
```

```json
{
  "metrics_enabled_default": false,
  "resource_provider_configs": [
    { "namespace": "Microsoft.KeyVault", "metrics_enabled": true }
  ]
}
```

10〜15 分待って、Storage / App Service のメトリクスが更新されなくなることを確認します。

```bash
./scripts/dd-check-metrics.sh query 'avg:azure.web_serverfarms.cpu_percentage{resource_group:rg-ddstudy-datadog}'
```

判定は **`age_min`** (最後のデータ点が何分前か) で行います。

```json
"last_value": 20.0,
"last_time": "2026-12-09 15:27:00",
"age_min": 27          ← 27 分前で止まっている
```

| `age_min` | 意味 |
| --- | --- |
| 0〜10 | 収集できている (Azure 側の遅延で数分ずれるのは正常) |
| それ以上 | 止まっている可能性。もう一度実行して**増え続けていれば確定** |

比較のため、止めていない Key Vault も見てみてください。
こちらは `age_min` が 1 桁のままのはずです。

```bash
./scripts/dd-check-metrics.sh query 'avg:azure.keyvault_vaults.availability{resource_group:rg-ddstudy-datadog}'
```

> **過去のデータは消えません。** 新しい点が来なくなるだけです。
> グラフは「ある時点からぱったり途切れる」見た目になります。

### 逆の使い方: 「VM だけ除外する」

`metrics_enabled_default: true` のまま、特定のプロバイダーだけ止めることもできます。

```json
{
  "metrics_enabled_default": true,
  "resource_provider_configs": [
    { "namespace": "Microsoft.Compute", "metrics_enabled": false }
  ]
}
```

**どちらの方針を取るかは運用のスタイル次第です。**

| 方針 | 設定 | 向いている場面 |
| --- | --- | --- |
| 許可リスト方式 | `metrics_enabled_default: false` + 必要なものを `true` | コストを厳密に管理したい。監視対象が決まっている |
| 拒否リスト方式 | `metrics_enabled_default: true` + 不要なものを `false` | とりあえず全部見たい。例外だけ外す |

#### 2 つの方式は、今日は同じ結果になる

ここは直感に反するので、きちんと押さえてください。

Datadog が対応しているプロバイダーは、現時点で 101 個あります。
**その 101 個すべてに明示的な指定を与えている限り、どちらの方式でも結果は同じです。**
「Key Vault だけ集める」状態は、次のどちらで書いても今日の挙動は変わりません。

```text
許可リスト: default = false  +  Key Vault を true          (例外 1 個)
拒否リスト: default = true   +  残り 100 個を false        (例外 100 個)
```

違いが出るのは、**リストに載っていないプロバイダーが現れたとき**だけです。

```text
今日 : Datadog が対応しているプロバイダーは 101 個
明日 : Datadog が Azure の新サービスに対応して 102 個目が増える

  許可リスト (default: false) → 102 個目は集まらない (明示していないから)
  拒否リスト (default: true)  → 102 個目は勝手に集まる (明示していないから)
```

ファイアウォールの default deny / default allow と同じ構図です。
**書いたルールの範囲では差が無く、ルールに無いものが来たときに初めて方針が効きます。**

| 方式 | 新しいプロバイダーが増えたら | だから |
| --- | --- | --- |
| 許可リスト | 集まらない | コストが勝手に増えない。監視対象が決まっているなら安全 |
| 拒否リスト | 自動で集まる | 取りこぼしがない。とりあえず全部見たいなら楽 |

Azure は新サービスを出し続け、Datadog の対応プロバイダーも増えます。
**101 という数字は今の時点のスナップショットにすぎません。**
「コスト管理」を理由に許可リスト方式を選ぶというのは、
この「勝手に増えない」性質を買っているということです。

### 元に戻す

Lab 4 で Storage / App Service のメトリクスも使うので、戻しておきます。

```bash
./scripts/dd-azure-scope.sh reset
```

### GUI で同じことをする

CLI を使わず、同じ設定を GUI だけで行えます。

**Integrations** → **Microsoft Azure** → **Configuration** タブ →
アプリ登録を選択 → **Metric Collection** タブ

Advanced Configuration は最初から展開されています。

1. 「Filter metrics by resource provider」の右上にある **Disable All** を押す

   確認ダイアログは出ません。101 個のトグルが一斉に OFF になり、
   タブの表示が `Enabled (0)` / `Disabled (101)` に変わります。

1. 検索ボックスに `KeyVault` と入力する

   部分一致で絞り込まれ、`Azure Key Vault  Microsoft.KeyVault` の 1 行だけが残ります。
   `Microsoft.KeyVault` とフルネームで入れても同じです。

1. その行のトグルを **ON** にする

   タブが `Enabled (1)` / `Disabled (100)` に変わります。

1. 画面下部に現れた **Save** を押す

> **保存ボタンは変更するまで現れません。** 何も触っていない状態では
> `Cancel` / `Save` が表示されないので、「保存ボタンが無い」と戸惑わないでください。
> トグルを 1 つでも動かすと下部に出てきます。

#### GUI の操作は API でどう表現されるか

保存したあとに CLI で見ると、**`dd-azure-scope.sh narrow` と完全に同じ内容**です。

```bash
./scripts/dd-azure-list.sh | jq '.[0] | {metrics_enabled_default, resource_provider_configs}'
```

```json
{
  "metrics_enabled_default": false,
  "resource_provider_configs": [
    { "namespace": "Microsoft.KeyVault", "metrics_enabled": true }
  ]
}
```

ここは見た目以上に賢い作りです。
画面上は「100 個を OFF にして 1 個を ON にした」ように見えますが、
API 側は **100 個分の `metrics_enabled: false` を並べていません。**
「既定を `false` にして、例外を 1 つだけ挙げる」という
**許可リスト方式に畳まれています** (3-3 冒頭の表の組み合わせそのものです)。

#### 拒否リスト方式を GUI で作る

同じ画面で、操作の向きを逆にします。

1. **Enable All** を押す → `Enabled (101)` / `Disabled (0)`
1. 止めたいプロバイダーを検索する (例: `Compute`)
1. **その行のトグルだけ** OFF にする → `Enabled (100)` / `Disabled (1)`
1. **Save**

結果はこうなります。

```json
{
  "metrics_enabled_default": true,
  "resource_provider_configs": [
    { "namespace": "Microsoft.Compute", "metrics_enabled": false }
  ]
}
```

#### GUI では「方式」を直接指定できない

2 つの操作を実測で比べると、こうなっていました。

| GUI の最終状態 | 保存される内容 | 方式 |
| --- | --- | --- |
| `Enabled (1)` / `Disabled (100)` | `default: false` + 例外 1 個 (`true`) | 許可リスト |
| `Enabled (100)` / `Disabled (1)` | `default: true` + 例外 1 個 (`false`) | 拒否リスト |

どちらも **Datadog が「例外が少なくなる側」を選んで保存しています。**
画面には `metrics_enabled_default` に相当するスイッチが無く、
「**将来増えるプロバイダーをどうするか**」という意思を入力する欄もありません。

つまり GUI では、**方式はトグルの状態から自動的に決まります。**
前項で見たとおり 2 つの方式は今日の挙動が同じなので、
101 個すべてを明示している間は問題になりません。
しかし「新しいプロバイダーが増えたときにどうするか」を意図して固定したい場合は、
`metrics_enabled_default` を明示できる **CLI / API を使ってください**。
`dd-azure-scope.sh` が毎回このフィールドを明示的に送っているのは、そのためです。

#### Advanced Configuration にある他の項目

同じ画面を下にスクロールすると、この Lab で扱う他のフィールドも並んでいます。

| 画面の項目 | API のフィールド |
| --- | --- |
| Filter metrics by resource provider | `metrics_enabled_default` / `resource_provider_configs` |
| Filter metrics by tags → **Hosts** | `host_filters` (VM 用。この教材では対象外) |
| Filter metrics by tags → **App Service Plans** | `app_service_plan_filters` (3-4 で扱う) |
| Filter metrics by tags → **Container Apps** | `container_app_filters` |
| Custom Metrics → Collect custom metrics from Azure Application Insights | `custom_metrics_enabled` (3-5 で扱う) |
| Usage Metrics → Collect metrics for your usage of Azure APIs vs. their quotas | `usage_metrics_enabled` |

タグフィルタの欄はどれも `key:value,key:value` 形式で、
**Show Filter Syntax** を開くと書き方の説明が出ます。

GUI で元に戻す場合は **Enable All** → **Save** です
(CLI なら前述の `./scripts/dd-azure-scope.sh reset`)。

---

## 3-4. 手段 3: タグで App Service Plan を絞る

`app_service_plan_filters` は、**Azure タグによるフィルタ**です。

```text
app_service_plan_filters = "datadog:true,env:prod"
```

意味は **OR** です。「どれか 1 つでも一致するプランだけを取り込む」。

そして重要な副作用があります。Datadog の画面 (App Service Plans 欄の `?`) には
こう書かれています。

> Filters are applied to the tags of App Service Plans.
> Filtering an App Service Plan will also filter all Apps and Functions
> running on the plan.
> **The tags of the Apps and Functions themselves are not used in filtering.**

読むべき点は 2 つです。

1. **プランを除外すると、その上のアプリと Function もまとめて除外される**
1. **アプリや Function 自身に付けたタグは、フィルタに一切使われない**

2 番目は見落としやすい罠です。
Web App に `datadog:true` を付けても**意味がありません**。
判定に使われるのは**プラン側のタグだけ**です。

```text
asp-ddstudy-free  (App Service Plan)   tags: datadog:true   ← これだけが見られる
  └ app-ddstudy-xxxxxx (Web App)       tags: datadog:true   ← 無視される
```

つまりプランにタグを 1 つ付けるだけで、
その上のアプリ全部の収集を制御できます。
Lab 2 で App Service Plan に `datadog = "true"` を付けたのはこのためです。

### 試してみる

絶対に一致しないタグを指定すると、App Service 系のメトリクスが全部止まります。

```bash
source scripts/00-env.sh

TENANT_ID=$(terraform -chdir=terraform output -raw datadog_tenant_name)
CLIENT_ID=$(terraform -chdir=terraform output -raw datadog_client_id)

# "datadog:false" のプランだけを取り込む = 1 つも該当しない
curl -sS --fail-with-body -X PUT "https://api.${DD_SITE}/api/v1/integration/azure" \
  -H "Content-Type: application/json" \
  -H "DD-API-KEY: ${DD_API_KEY}" \
  -H "DD-APPLICATION-KEY: ${DD_APP_KEY}" \
  -d "$(jq -n --arg t "$TENANT_ID" --arg c "$CLIENT_ID" '{
        tenant_name: $t, client_id: $c,
        secretless_auth_enabled: true,
        metrics_enabled: true,
        metrics_enabled_default: true,
        resource_collection_enabled: true,
        custom_metrics_enabled: false,
        automute: false,
        app_service_plan_filters: "datadog:false"
      }')" | jq .
```

10〜15 分後、`azure.app_services.*` と `azure.web_serverfarms.*` が
更新されなくなります。Key Vault と Storage は動き続けます。

**正しいタグに直して戻します。**

```bash
curl -sS --fail-with-body -X PUT "https://api.${DD_SITE}/api/v1/integration/azure" \
  -H "Content-Type: application/json" \
  -H "DD-API-KEY: ${DD_API_KEY}" \
  -H "DD-APPLICATION-KEY: ${DD_APP_KEY}" \
  -d "$(jq -n --arg t "$TENANT_ID" --arg c "$CLIENT_ID" '{
        tenant_name: $t, client_id: $c,
        secretless_auth_enabled: true,
        metrics_enabled: true,
        metrics_enabled_default: true,
        resource_collection_enabled: true,
        custom_metrics_enabled: false,
        automute: false,
        app_service_plan_filters: ""
      }')" | jq .
```

> `app_service_plan_filters` を空文字にすると「フィルタなし = 全部取り込む」に戻ります。

### GUI でタグフィルタを設定する

**Integrations** → **Microsoft Azure** → **Configuration** タブ →
アプリ登録を選択 → **Metric Collection** タブ →
**Advanced Configuration** の「Filter metrics by tags」

3-3 で操作したリソースプロバイダーの一覧の、すぐ下にあります。
画面の説明文はこうです。

> Metric collection can be limited for the Azure resource types listed below.
> When a tag filter is set, metrics will only be collected for resources with
> a matching tag.

入力欄は 3 つあり、API のフィールドと 1 対 1 で対応しています。

| 画面の欄 | API のフィールド | 対象リソース |
| --- | --- | --- |
| **Hosts** | `host_filters` | Virtual Machine |
| **App Service Plans** | `app_service_plan_filters` | App Service Plan (とその上のアプリ) |
| **Container Apps** | `container_app_filters` | Container Apps |

どの欄もプレースホルダーが `key:value,key:value` になっており、
カンマ区切りで複数指定できます。

#### 手順

1. **App Service Plans** の欄に `datadog:false` と入力する

   「一致するプランが 1 つも無い」状態を作ります
   (Lab 2 で付けたタグは `datadog:true` のため)。

1. 画面下部に現れた **Save** を押す

1. 10〜15 分待って、App Service 系の更新が止まることを確認する

   ```bash
   ./scripts/dd-check-metrics.sh query 'avg:azure.web_serverfarms.cpu_percentage{resource_group:rg-ddstudy-datadog}'
   ```

   `age_min` が 10 を超えて増え続ければ、収集が止まっています。
   Key Vault と Storage は `age_min` が 1 桁のまま動き続けます。

1. 欄を**空にして** **Save** → フィルタなし (全部取り込む) に戻ります

#### フィルタの書き方

欄の上にある **Show Filter Syntax** を開くと、画面内に正確な仕様が出ます。

| 記法 | 意味 |
| --- | --- |
| `key:value` | 許可リスト。このタグを持つリソースを取り込む |
| `!key:value` | 除外。このタグを持つリソースを外す |
| `?` | 1 文字のワイルドカード |
| `*` | 複数文字のワイルドカード |

**組み合わせの規則がここの肝です。**

> Metrics will only be collected for resources that have **at least one** of
> the tags in the filter.

画面に載っている 3 つの例が、そのまま規則の説明になっています。

| 書き方 | 意味 |
| --- | --- |
| `datadog:monitored,env:prod*` | **どちらか**のタグを持てば取り込む |
| `!env:staging,!testing` | **どちらか**のタグを持てば除外する |
| `datadog:monitored,!region:us-east-?` | `datadog:monitored` を持ち、**かつ** `region:us-east-?` を持たないものだけ |

整理すると次のようになります。

```text
許可タグどうし : OR   (どれか 1 つ当たれば対象)
除外タグどうし : OR   (どれか 1 つ当たれば除外)
許可 と 除外   : AND  (許可に当たり、かつ除外に当たらない)
```

**カンマ = OR** です。
3-3 で見たクエリのタグフィルタ (`{a,b}` が AND) とは**逆なので注意**してください。
同じ「カンマ区切りのタグ」でも、収集フィルタとクエリでは意味が違います。

この節の実験で `datadog:false` を入れると App Service 系が全部止まったのは、
「`datadog:false` を持つプランが 1 つも無い」= 許可リストに 1 件も当たらない、
という状態になるからです。

> **GUI なら「全部送る」を気にしなくてよい**
>
> 3-3 で触れたとおり `PUT /api/v1/integration/azure` は**置き換え**なので、
> 上の curl の例では `secretless_auth_enabled` などを毎回すべて送っています。
> GUI はこの詰め替えを内部でやってくれるので、
> **変えたい欄だけ触って Save すれば済みます。**
> 手で API を叩くときだけ注意が必要、という違いです。

---

## 3-5. Datadog 側の課金を正しく理解する

ここは学習と実務の両方で効く知識なので、整理しておきます。

### 課金ホストとしてカウントされるもの

| Azure リソース | Datadog の課金 |
| --- | --- |
| Virtual Machine | **1 台 = 1 ホスト** |
| App Service Plan (B1 以上) | **ノード 1 つ = 1 ホスト** |
| App Service Plan (**Free / Shared / Dynamic**) | **カウントされない** |
| AKS のノード | ノード 1 つ = 1 ホスト (実体は VM) |

> **「エージェントを入れていないから無料」ではありません。**
>
> この教材のインテグレーションは、Datadog が Azure Monitor を
> **ポーリングして取りに行く (pull)** 方式です。サーバーに何もインストールしません。
> それでも VM は課金対象になります。公式ドキュメントの表現はこうです。
>
> > These machines are billable **regardless of whether the Datadog Agent is installed**.
>
> 課金を決めるのは**収集方式ではなく、リソースの種類**です。
> 「ホストとして数えられるものか否か」だけが効きます。
>
> 逆に、同じ VM に Agent を入れても**二重課金にはなりません**。
> ("You are not billed twice if you are running the Agent on an Azure VM
> picked up by the Azure integration.")

### 課金ホストにならないもの

Key Vault、Storage Account、SQL Database、Redis Cache、Load Balancer など、
**上記以外の Azure リソースのメトリクス収集は、Datadog の月額課金に影響しません。**

**`resource_collection_enabled` (構成情報の収集) も課金対象外**です。
取得元が Azure Resource Manager で、ARM の API コールには課金メーターがないため、
Azure 側にもコストは乗りません
(詳細は [Lab 1 の「Resource Collection は課金に影響するか」](03-lab1-keyvault.md))。

だからこの教材は Key Vault から始めました。
「無料で端から端まで学べて、しかも挙動が見やすい」からです。

### 別枠で課金されうるもの

| 項目 | 内容 | 対策 |
| --- | --- | --- |
| カスタムメトリクス | `custom_metrics_enabled: true` にすると、スコープ内の Application Insights のカスタムメトリクスをすべて取り込む。これは Datadog のカスタムメトリクスとして課金される | **既定の `false` のままにする。** 必要になったら範囲を絞ってから有効化 |
| ログ | 取り込んだログは別枠の課金。Configuration タブの **Configure Log Forwarding** から設定する | この教材ではログを扱わない |
| APM / トレース | App Service への serverless-init 等を入れた場合 | この教材では扱わない |
| CSPM | `cspm_enabled: true` にすると Cloud Security Management の対象になり、**別 SKU の課金**が発生する | **既定の `false` のままにする** |

### カスタムメトリクスが危険な理由

上の表の 1 行目は、この教材で唯一「請求が跳ねうる」設定なので、
なぜ危険なのかを分解しておきます。

#### そもそもカスタムメトリクスとは

**アプリのコードが自分で定義して送るメトリクス**です。Azure が勝手に測るものではありません。

```csharp
// Application Insights SDK の例
telemetry.GetMetric("OrderProcessed").TrackValue(1);
telemetry.GetMetric("CartTotal").TrackValue(8200);
```

「注文が何件処理されたか」「カートの平均金額」のような、
Azure から見ても中身が分からない**ビジネス固有の数値**です。

| | 標準メトリクス (プラットフォームメトリクス) | カスタムメトリクス |
| --- | --- | --- |
| 誰が作るか | Azure が自動で測る | **アプリのコードが送る** |
| 例 | `service_api_hit` / CPU 使用率 / 応答時間 | `OrderProcessed` / `CartTotal` |
| この教材で扱ったもの | `azure.*` のすべて ← **こちら** | 扱わない |
| Datadog の課金 | **対象外** | **対象** |

Lab 1・2 で見てきた `azure.keyvault_vaults.*` や `azure.app_services.*` は
すべて標準メトリクス側なので、何件増えても Datadog の請求には影響しません。

#### 危険な理由 1: 課金単位が「時系列の本数」

Datadog でのカスタムメトリクス 1 件は、**メトリクス名とタグ値の組み合わせ 1 通り**です。
メトリクスの種類数ではありません。

ここで Azure 側のディメンション (タグ) が効いてきます。
Microsoft の公式ドキュメントが挙げている例がそのまま答えです。

```text
メトリクス「サーバー応答時間」+ ディメンション Region / Department / CustomerID

   10 リージョン ×  20 部門 ×   100 顧客 =     20,000 時系列
  100 リージョン × 200 部門 × 2,000 顧客 = 40,000,000 時系列
```

アプリ側は「メトリクスを 1 個追加しただけ」のつもりでも、
Datadog 側では**数万件のカスタムメトリクス**として計上されます。

#### 危険な理由 2: 取り込むものを選べない

こちらのほうが厄介です。Datadog の公式ドキュメントはこう書いています。

> If you enable the collection of custom metrics, Datadog collects **all** custom
> metrics written to **any** Azure App Insights instances with the scope of the
> integration.

**「このアプリのこのメトリクスだけ」という指定ができません。**
インテグレーションのスコープ内にある全 Application Insights インスタンスの
全カスタムメトリクスが、まとめて入ってきます。
別のチームが高カーディナリティなメトリクスを仕込んでいれば、それも巻き込みます。

自分のサブスクリプションに Application Insights が何個あるかは、こう確認できます。

```bash
./scripts/dd-check-metrics.sh query 'sum:azure.insights_components.count{*}'
```

`0` より大きければ、`custom_metrics_enabled: true` にした瞬間に
**中身の分からないメトリクスが入ってくる**ということです。

#### いつ `true` にするのか

アプリのビジネス指標を Datadog のダッシュボードやアラートで一緒に扱いたいときです。
ただし順序が大事で、**先に 3-2 のロール割り当てスコープを絞ってから**有効化します。
関係ない Application Insights が視界に入らない状態を作るのが先です。

> Azure Monitor へ直接カスタムメトリクスを送る機能自体はプレビュー扱いのまま
> 一般提供されない方針で、Microsoft は Application Insights + OpenTelemetry への
> 移行を推奨しています。新規に作るなら OpenTelemetry 経由が無難です。

### Azure 側のコスト

**Datadog 側がゼロでも、Azure 側がゼロとは限りません。**

| 項目 | 課金 |
| --- | --- |
| プラットフォームメトリクスの取り込み・保存 | **無料** |
| **メトリクス API のクエリ** | **月 100 万コールまで無料。超過分は課金** |

Datadog は約 2 分間隔で Azure Monitor のメトリクス API をポーリングします
(pull 方式なので、収集は全部 API コールです)。

無料枠がどのくらいの規模かを見積もってみます。

```text
2 分間隔 = 1 時間に 30 回 = 1 か月に約 21,600 回のポーリング

1,000,000 コール ÷ 21,600 ポーリング ≒ 1 回あたり 46 コール
```

つまり **1 回のポーリングで 46 コールを超える規模**になると、
無料枠に収まらなくなる計算です。
リソースが数個の学習環境ではまったく届きませんが、
**監視対象が増えるほどコール数は増えます。**

ここが **1 サブスクリプション = 1 アプリ登録**を基本にする理由です。
同じサブスクリプションを 2 つのアプリ登録で監視すると、
まったく同じメトリクスを二重に取りに行くことになり、**コール数がそのまま倍**になります。
公式ドキュメントも、重複監視で Azure Monitor のコストが増えうると注意しています。

---

## 3-6. 実務での設計指針まとめ

```text
1. まずロール割り当てのスコープを最小にする
     → 見せる必要のないリソースグループは最初から除外する

2. 次に resource_provider_configs で使うサービスだけに絞る
     → 許可リスト方式 (metrics_enabled_default: false) が管理しやすい

3. App Service Plan / Container Apps はタグでフィルタする
     → Azure のタグ設計を Datadog から逆算して決める

4. custom_metrics_enabled は原則 false
     → 必要になってから、範囲を確認して有効化する

5. 1 サブスクリプション = 1 アプリ登録
     → 重複監視は Azure Monitor のコスト増と設定の混乱を招く
```

---

## 3-7. 確認クイズ

1. 最も強力な絞り込み手段は何ですか？ なぜ強力なのですか？
1. `metrics_enabled_default: false` だけを設定すると、何が起きますか？
1. `PUT /api/v1/integration/azure` で `secretless_auth_enabled` を送り忘れると何が起きますか？
1. App Service Plan をタグで除外すると、その上の Web App はどうなりますか？
1. Key Vault を 100 個監視すると、Datadog の請求はどうなりますか？

<details>
<summary>答え</summary>

1. ロール割り当てのスコープを絞ることです。Datadog 側の設定ではなく Azure 側の権限なので、Datadog からは物理的に見えなくなります。設定ミスで漏れることがありません。
1. `resource_provider_configs` に何も書いていなければ、**すべてのプロバイダーの収集が止まります**。許可リスト方式では「例外を書く」セットで使います。
1. PUT は置き換えなので `secretless_auth_enabled` が既定値の `false` に戻り、Datadog がクライアントシークレットを探し始めて認証が壊れます。
1. その App Service Plan 上のアプリと Function のメトリクスもまとめて除外されます。
1. 変わりません。Key Vault は課金ホストとしてカウントされません。

</details>

---

前 ← [Lab 2: PaaS を増やす](04-lab2-paas.md) ／
次 → [Lab 4: ダッシュボードとモニター](06-lab4-dashboard-monitor.md)
