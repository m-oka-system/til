# Lab 2: 監視対象の PaaS を増やす

> ゴール: 「新しい Azure リソースを作ると、何もしなくても Datadog に出てくる」
> という挙動を体験し、名前空間とタグの仕組みを理解する。
>
> 前提: [Lab 1](03-lab1-keyvault.md) が完了していること (消していないこと)
>
> 所要時間: 30 分

---

## 2-0. この Lab で学ぶ一番大事なこと

Lab 1 で繋いだインテグレーションは、
**サブスクリプション全体を自動で探索しています。**

だから新しいリソースを作ったとき、Datadog 側で**何も設定する必要がありません**。
`Monitoring Reader` のスコープ内に現れたリソースは、
次のポーリング (約 2 分後) から自動的に収集が始まります。

この「自動発見 (auto-discovery)」が、
クラウドインテグレーションがエージェント方式より楽な理由です。

逆に言うと、**放っておくと勝手に収集範囲が増える**わけで、
その制御方法は [Lab 3](05-lab3-scope.md) で扱います。

---

## 2-1. 追加する PaaS と、選定理由

| リソース | Datadog の名前空間 | Azure の課金 | Datadog の課金 |
| --- | --- | --- | --- |
| Storage Account (空) | `azure.storage_storageaccounts.*` ほか 4 つ | 容量・操作課金。空なら月数円未満 | ホスト扱いされない = 0 |
| App Service Plan **F1 (Free)** | `azure.web_serverfarms.*` | **無料** | **Free ティアはホストとしてカウントされない** |
| Linux Web App | `azure.app_services.*` | プランに含まれる | 同上 |

> **なぜ App Service Plan は F1 なのか**
>
> Datadog は App Service Plan の**ノード (インスタンス) をホストとして課金カウント**します。
> ただし **Free / Shared / Dynamic ティアのプランはノード数を持たないため、
> Datadog の請求に影響しません**。
> B1 以上にすると Azure 側も時間課金になり、Datadog 側も課金ホストが増えます。
> 学習では必ず F1 を使ってください。

---

## 2-2. Terraform で追加する

Lab 2 用のファイルは `lab2-paas.tf.disabled` という名前で置いてあります。
Terraform は `*.tf` だけを読み込むので、このままでは無視されます。

> これは学習用のトリックです。実務では変数によるフラグやモジュール分割を使います。

有効化して適用します。

```bash
cd "$(git rev-parse --show-toplevel)/datadog/metrics/terraform"

mv lab2-paas.tf.disabled lab2-paas.tf

terraform plan   # 追加されるのは 3 つだけであることを確認
terraform apply  # → yes
```

`plan` では次の 3 つが `+ create` になります。

```text
+ azurerm_storage_account.study
+ azurerm_service_plan.study
+ azurerm_linux_web_app.study
```

**Datadog 側の設定は一切変更しません。** ここが Lab 2 の主題です。

適用後の出力を確認します。

```bash
terraform output storage_account_name
terraform output app_service_plan_name
terraform output web_app_url
```

Web App が立ち上がったか確認します (初回は 1〜2 分かかります)。

```bash
curl -sS -o /dev/null -w 'HTTP %{http_code}\n' "$(terraform output -raw web_app_url)"
```

`HTTP 200` が返れば OK です (アプリコードを置いていないので、
Azure の既定のランディングページが返ります)。

---

## 2-3. 新しいメトリクスが勝手に出てくるのを確認する

5〜10 分待ってから、Datadog 側に増えたメトリクス名を見ます。

```bash
cd "$(git rev-parse --show-toplevel)/datadog/metrics"
source scripts/00-env.sh
./scripts/dd-check-metrics.sh list
```

Lab 1 のときより一覧がぐっと増えているはずです。

```text
  azure.app_services.count
  azure.app_services.cpu_time
  azure.app_services.memory_working_set
  ...
  azure.keyvault_vaults.availability
  ...
  azure.storage_storageaccounts.availability
  azure.storage_storageaccounts.used_capacity
  azure.storage_storageaccounts_blobservices.blob_capacity
  azure.storage_storageaccounts_blobservices.blob_count
  azure.storage_storageaccounts_queueservices.availability
  azure.storage_storageaccounts_tableservices.availability
  ...
  azure.web_serverfarms.count
  azure.web_serverfarms.cpu_percentage
  azure.web_serverfarms.memory_percentage
```

**Datadog 側で何も設定していないのに増えました。** これが自動発見です。

---

## 2-4. 名前空間の構造を読む

ここで Datadog のメトリクス名の付け方を整理します。

### 基本の規則

```text
azure . <リソースプロバイダーを小文字にしたもの> . <メトリクス名をスネークケースにしたもの>
```

| Azure のリソースの種類 | Datadog の名前空間 |
| --- | --- |
| `Microsoft.KeyVault/vaults` | `azure.keyvault_vaults` |
| `Microsoft.Storage/storageAccounts` | `azure.storage_storageaccounts` |
| `Microsoft.Web/serverfarms` (App Service Plan) | `azure.web_serverfarms` |
| `Microsoft.Web/sites` (Web App / Function App) | **`azure.app_services`** ← 例外 |

`Microsoft.Web/sites` だけは `azure.web_sites` ではなく **`azure.app_services`** です。
歴史的な理由による例外で、よく引っかかるポイントなので覚えておいてください。

### サブ名前空間 (Storage の場合)

Storage Account は 1 つのリソースの中に 4 つのサービスを持つので、
Datadog 側も階層になります。

```text
azure.storage_storageaccounts.*                アカウント全体 (容量・トランザクション)
  ├─ azure.storage_storageaccounts_blobservices.*    Blob
  ├─ azure.storage_storageaccounts_fileservices.*    File Share
  ├─ azure.storage_storageaccounts_queueservices.*   Queue
  └─ azure.storage_storageaccounts_tableservices.*   Table
```

「Blob の容量が知りたいのに `azure.storage_storageaccounts.used_capacity` を見ていて
数字が合わない」というのは定番のつまずきです。
**用途別に探すときはサブ名前空間を疑ってください。**

### 粒度の違い

```bash
# 1 分粒度のメトリクス (すぐ出る)
./scripts/dd-check-metrics.sh query 'avg:azure.web_serverfarms.cpu_percentage{resource_group:rg-ddstudy-datadog}'

# 1 時間粒度のメトリクス (出るまで最大 1 時間かかる)
./scripts/dd-check-metrics.sh query 'avg:azure.storage_storageaccounts.used_capacity{resource_group:rg-ddstudy-datadog}'
```

容量系のメトリクス (`used_capacity`、`blob_capacity`、`blob_count` など) は
**Azure Monitor 側が 1 時間おきにしか出しません**。
「設定が間違っている」のではなく「そういうメトリクス」なので、
出ないときは粒度を疑ってください。

---

## 2-5. Web App のメトリクスを動かす

```bash
./scripts/gen-webapp-traffic.sh 100
```

2〜10 分後に確認します。

```bash
./scripts/dd-check-metrics.sh query 'sum:azure.app_services.requests{resource_group:rg-ddstudy-datadog}'
./scripts/dd-check-metrics.sh query 'sum:azure.app_services.http2xx{resource_group:rg-ddstudy-datadog}'
```

GUI の Metrics Explorer で見ると良いものはこのあたりです。

| メトリクス | 意味 |
| --- | --- |
| `azure.app_services.requests` | リクエスト総数 |
| `azure.app_services.http2xx` / `http4xx` / `http5xx` | ステータス別の数 |
| `azure.app_services.average_response_time` | 平均応答時間 |
| `azure.app_services.memory_working_set` | 使用メモリ |
| `azure.web_serverfarms.cpu_percentage` | プラン全体の CPU 使用率 |
| `azure.web_serverfarms.number_of_sites` | プラン上のサイト数 (= 1) |

> **F1 ティアの注意**: Free ティアには 1 日あたりの CPU 時間上限があります。
> 使い切るとアプリが一時停止し、`http403` が増えます。
> 学習の範囲 (数百リクエスト) では問題になりませんが、
> 負荷テストのような使い方はしないでください。
> なお `azure.app_services.http403` が立つ様子を見るのは、
> それ自体が良い学習材料でもあります。

---

## 2-6. Azure のタグが Datadog のタグになることを確認する

Terraform では App Service Plan にだけ追加のタグを付けています。

```hcl
# lab2-paas.tf
resource "azurerm_service_plan" "study" {
  ...
  tags = merge(
    var.tags,
    var.enable_webapp_traffic_tag ? { datadog = "true" } : {}
  )
}
```

Datadog 側で確認します。

```bash
# datadog:true タグが付いたプランだけに絞ったクエリ
./scripts/dd-check-metrics.sh query 'avg:azure.web_serverfarms.cpu_percentage{datadog:true}'
```

GUI なら Metrics Explorer の `from` に `datadog:true` を入れてみてください。
App Service Plan のメトリクスだけがヒットします。

このタグは [Lab 3](05-lab3-scope.md) で収集対象の絞り込みに使います。

### タグ設計の考えどころ

Azure のタグがそのまま Datadog の検索キーになるので、
**最初から Datadog での使い方を意識してタグを設計する**と後が楽になります。

| タグの例 | Datadog での使い道 |
| --- | --- |
| `env:prod` / `env:stg` / `env:study` | 環境ごとにダッシュボードを切り替える (テンプレート変数) |
| `service:checkout` | サービス単位でメトリクスを横断集計する |
| `team:platform` | モニターの通知先をチームごとに分ける |
| `datadog:true` | 収集対象かどうかのフラグ (Lab 3 で使う) |

---

## 2-7. 振り返りと確認クイズ

この Lab でわかったこと。

1. 新しいリソースは**自動発見**され、Datadog 側の設定変更は不要
1. メトリクス名は `azure.<プロバイダー>.<メトリクス>` という規則。`Microsoft.Web/sites` → `azure.app_services` は例外
1. Storage のようにサブ名前空間を持つものがある
1. 容量系など 1 時間粒度のメトリクスがある
1. Azure のタグは自動で Datadog のタグになる

### クイズ

1. Storage Account を追加したとき、Datadog 側でどんな設定が必要でしたか？
1. Web App (`Microsoft.Web/sites`) のメトリクス名前空間は何ですか？
1. Blob の件数を知りたいとき、どの名前空間を見ますか？
1. `used_capacity` がなかなか出てこないのはなぜですか？
1. App Service Plan を B1 に変えると何が起きますか？

<details>
<summary>答え</summary>

1. 何も必要ありません。インテグレーションがサブスクリプションを自動探索するので、約 2 分後から収集が始まります。
1. `azure.app_services.*` です (`azure.web_sites` ではありません)。
1. `azure.storage_storageaccounts_blobservices.blob_count` です。アカウント全体の名前空間ではなく Blob のサブ名前空間を見ます。
1. 容量系メトリクスは Azure Monitor 側が 1 時間粒度でしか出さないためです。
1. Azure 側で時間課金が発生し、さらに Datadog 側でもプランのノードが課金ホストとしてカウントされます。学習では F1 を使います。

</details>

---

前 ← [Lab 1: Key Vault](03-lab1-keyvault.md) ／
次 → [Lab 3: 収集範囲とコストを制御する](05-lab3-scope.md)
