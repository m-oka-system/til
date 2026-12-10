# Lab 1: Key Vault のメトリクスを Datadog に出す

> ゴール: Azure Key Vault のメトリクスが Datadog のグラフに表示され、
> 自分が叩いた API コールの回数がグラフに現れるところまでを確認する。
>
> 所要時間: 40 分 (うち待ち時間 10 分)

---

## この Lab で作るもの

```text
Azure                                        Datadog
┌──────────────────────────────────┐
│ rg-ddstudy-datadog               │
│   └ kv-ddstudy-xxxxxx (Key Vault)│──┐
│                                  │  │ メトリクス
│ Entra ID                         │  │
│   └ アプリ登録                     │  │
│       ├ フェデレーション資格情報 ────┼──┼→ 約 2 分ごとにポーリング
│       └ サービスプリンシパル         │  │
│           └ Monitoring Reader ───┼──┘
│              (サブスクリプション)    │
└──────────────────────────────────┘
```

Terraform ファイルは 1 つずつコメント付きなので、
作業の前に `terraform/main.tf` と `terraform/datadog-identity.tf` を
ざっと目を通しておくと理解が早くなります。

---

## 手順 1. Datadog から Issuer と Subject を取得する

**ここが最初で、一番大事なステップです。**

なぜ最初なのか: Azure 側に置く「照合条件」は Datadog が決めた値なので、
Terraform を実行する**前に**その値を知る必要があります
([第 2 章](02-secretless-auth.md) の仕組みを思い出してください)。

### 操作

1. Datadog にログインする
1. 左メニュー **Integrations** → **Integrations** を開く
1. 検索ボックスに `Azure` と入力し、**Microsoft Azure** のタイルを開く
1. **Configuration** タブを選ぶ
1. **`+ Add New App Registration`** をクリック
1. セットアップ方法を選ぶ画面で **Terraform** を選ぶ
1. 認証方法で **Secretless Auth** を選ぶ

> **セットアップ方法は 3 つ (Quickstart / Terraform / Existing App Registration)
> ありますが、`Issuer` と `Subject` はどれを選んでも同じ値です** (組織ごとに固定の値のため)。
> この時点ではアプリ登録がまだ存在せず、Client ID を入力できないので、
> ID の入力を求められない **Terraform** を選ぶのが確実です。
> 手順 4-B で GUI 登録を選ぶ場合は、この画面に
> **Existing App Registration** を選んで戻ってきます。

すると、こんな情報が表示されます (値は組織ごとに違います)。

```text
Issuer   : https://.../.../<組織ごとの値>
Subject  : <組織ごとの値>            ← "External ID" と書かれている場合もある
Audience : api://AzureADTokenExchange
```

**Issuer と Subject をコピーしてください。**

> **画面が説明と違う場合**
>
> Datadog の UI は更新されることがあります。探すキーワードは次の 3 つです。
>
> - `Secretless Auth`
> - `Federated credential` / `Federated identity`
> - `External ID`
>
> すでに別のアプリ登録を登録済みの環境では、
> Configuration タブで対象のアプリ登録を選び
> **`Set Up Secretless Auth`** をクリックしても同じ値が表示されます。
>
> ---
>
> **Terraform スニペットも表示されますが、今回は使いません**
>
> Datadog は `azuread_application` から `datadog_integration_azure` まで
> 一式のスニペットを出してくれます。便利ですが、この教材では
> 「Azure は Terraform、Datadog は GUI / CLI」という分担を学ぶため、
> Azure 部分は自分の Terraform コードで作り、Datadog 部分は手順 4 で登録します。
> 表示されたスニペットは、答え合わせとして読んでおくと勉強になります。

---

## 手順 2. terraform.tfvars を埋める

```bash
cd "$(git rev-parse --show-toplevel)/datadog/metrics/terraform"

# まだコピーしていなければ
cp terraform.tfvars.example terraform.tfvars
```

`terraform.tfvars` を開いて 3 つを埋めます。

```hcl
subscription_id = "<az account show --query id -o tsv の値>"

datadog_oidc_issuer  = "<手順 1 でコピーした Issuer>"
datadog_oidc_subject = "<手順 1 でコピーした Subject>"
```

> **コピペの注意**: 前後の空白、末尾のスラッシュの有無で認証が失敗します。
> 手で打ち直さず、必ずコピー＆ペーストしてください。

---

## 手順 3. Azure 側を Terraform で作る

```bash
# プロバイダーを取得する (初回のみ、数十秒)
terraform init

# 何が作られるか確認する
terraform plan
```

`plan` の出力で、作られるものが 8 つであることを確認してください。

| リソース | 何者か |
| --- | --- |
| `random_string.suffix` | 名前の重複を避けるランダム文字列 |
| `azurerm_resource_group.study` | リソースグループ |
| `azurerm_key_vault.study` | **監視対象の Key Vault** |
| `azurerm_role_assignment.me_key_vault_reader` | 自分に Key Vault Reader (手順 6 で API を叩くため) |
| `azuread_application.datadog` | **アプリ登録** = Datadog の身分証 |
| `azuread_service_principal.datadog` | そのアプリの実体。ロールはここに付く |
| `azuread_application_federated_identity_credential.datadog` | **OIDC の信頼設定** |
| `azurerm_role_assignment.datadog_monitoring_reader` | **Monitoring Reader をサブスクリプションに付与** |

`client_secret` や `azuread_application_password` が**出てこない**ことを確認してください。
これがパスワードレスの証拠です。

適用します。

```bash
terraform apply
# → yes を入力
```

完了すると、こんな出力が出ます。

```text
next_steps = <<EOT

  ✅ Azure 側の準備ができました。

    Tenant ID : xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
    Client ID : xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
    Key Vault : kv-ddstudy-a1b2c3
  ...
EOT
```

### Azure 側ができたか確認する

```bash
CLIENT_ID=$(terraform output -raw datadog_client_id)

# (1) フェデレーション資格情報が登録されているか
az ad app federated-credential list --id "$CLIENT_ID" \
  --query '[].{name:name, issuer:issuer, subject:subject, audiences:audiences}' -o yaml

# (2) クライアントシークレットが「存在しない」ことの確認 (空のはず)
az ad app credential list --id "$CLIENT_ID" -o table

# (3) Monitoring Reader が付いているか
az role assignment list --assignee "$CLIENT_ID" \
  --subscription "$(terraform output -raw subscription_id)" \
  --query '[].{role:roleDefinitionName, scope:scope}' -o table
```

(1) に手順 1 の値が、(3) に `Monitoring Reader` が出て、
**(2) が空**であれば完璧です。

<details>
<summary>apply が失敗した場合</summary>

| エラー | 原因と対処 |
| --- | --- |
| `AuthorizationFailed` (ロール割り当て) | サブスクリプションに対する権限不足。Owner または User Access Administrator が必要 |
| `Insufficient privileges to complete the operation` | アプリ登録を作る権限がない。[第 1 章 1-3 (B)](01-prerequisites.md) を参照 |
| `PrincipalNotFound` | サービスプリンシパルの複製待ち。`terraform apply` をもう一度実行すれば通る |
| `VaultAlreadyExists` | Key Vault 名が世界で重複。`prefix` を変えるか `terraform apply -replace=random_string.suffix` |
| `resource provider ... not registered` | `providers.tf` の `provider "azurerm"` に `resource_provider_registrations = "none"` を追記して再実行 |

</details>

---

## 手順 4. Datadog にアプリ登録を登録する

ここからが Datadog 側です。**A (CLI) か B (GUI) のどちらか一方だけを実行してください。**
両方実行すると、2 回目が `409 already exists` で失敗します。

**どちらを選んでもクライアントシークレットは不要です。**
Datadog の GUI は既存のアプリ登録に対する Secretless Auth に対応しているので、
「シークレットを避けたいから CLI を使う」という選び方はもう必要ありません。

| | 手順 4-A (CLI) | 手順 4-B (GUI) |
| --- | --- | --- |
| クライアントシークレット | 不要 | 不要 |
| 入力ミス | Terraform の出力をそのまま送るので起きない | Tenant ID / Client ID を手で貼るので起きうる |
| 同じ設定の再現 | スクリプトを再実行すれば同じ状態になる | 画面を手でたどり直す |
| 学べること | 設定が API のどのフィールドに対応するか | 設定項目の意味と全体像 |

迷ったら **4-A (CLI)** を選んでください。設定が JSON で可視化されるぶん、
[Lab 3](05-lab3-scope.md) の絞り込みが理解しやすくなります。

### 手順 4-A. CLI で登録する

**Terraform の出力をそのまま Datadog へ送る経路です。**

```bash
cd "$(git rev-parse --show-toplevel)/datadog/metrics"
source scripts/00-env.sh
./scripts/dd-azure-create.sh
```

スクリプトは送信前に内容を表示します。

```json
{
  "tenant_name": "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx",
  "client_id": "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx",
  "secretless_auth_enabled": true,
  "metrics_enabled": true,
  "resource_collection_enabled": true,
  "custom_metrics_enabled": false,
  "automute": false
}
```

**`client_secret` というフィールドがないこと**を確認して `y` を入力します。

| フィールド | 意味 |
| --- | --- |
| `tenant_name` | テナント ID。名前が `name` なのに ID を入れるのは Datadog の歴史的な事情 |
| `client_id` | アプリ登録のアプリケーション ID |
| `secretless_auth_enabled` | **これが true だと client_secret が不要になる** |
| `metrics_enabled` | メトリクス収集の ON/OFF |
| `resource_collection_enabled` | リソースのメタデータと構成情報も集めるか。リソース一覧の把握に使われる |
| `custom_metrics_enabled` | Application Insights のカスタムメトリクスも取るか。**Datadog のカスタムメトリクス課金が発生しうるので false** ([Lab 3 の解説](05-lab3-scope.md)) |
| `automute` | VM の計画停止中にアラートを止めるか。VM がないので false |

空の JSON `{}` が返れば成功です。

```bash
# 登録内容を確認する
./scripts/dd-azure-list.sh
```

`secretless_auth_enabled: true`、`errors: []` になっていれば OK です。

### 手順 4-B. GUI で登録する

手順 3 で Terraform が作ったアプリ登録を、**シークレットを一度も作らずに**
GUI だけで登録します。

まず、画面に貼り付ける 2 つの値を手元に出しておきます。

```bash
cd "$(git rev-parse --show-toplevel)/datadog/metrics/terraform"
terraform output -raw datadog_tenant_name; echo
terraform output -raw datadog_client_id; echo
```

#### Datadog UI での操作

1. **Integrations** → **Microsoft Azure** → **Configuration** タブ →
   **`+ Add New App Registration`**
1. **Select setup method** で **Existing App Registration** を選ぶ

   > **Quickstart** を選んではいけません。アプリ登録もインストールスクリプトが
   > 作ってしまうため、手順 3 で作ったものとは別のアプリ登録になります。

1. **1 General Configuration**
   - **Tenant ID** … `datadog_tenant_name` の値を貼る
   - **Client ID** … `datadog_client_id` の値を貼る
   - **Enable Automute** … **OFF にする**
1. **2 Authentication** で **Secretless Auth** を選ぶ
   - その下に 2 つ目の「Select setup method」(**Azure CLI** / Terraform / Azure Portal)
     が現れます。どれを選んでも構いません
   - 既定の **Azure CLI** では `az ad app federated-credential create ...` という
     コマンドが表示されますが、**実行しません** (理由は下記)
   - **Verify Credential** を押す → **Credential Verified!** が緑で出れば成功
1. **3 Metric Collection** … **Enable Metric Collection** は ON のまま
   - **Advanced Configuration** を開くと「Filter metrics by resource provider」に
     101 個のプロバイダーが並びます。**全部 ON のままにしてください** (理由は下記)
   - さらに下へスクロールし、**Custom Metrics** の
     「Collect custom metrics from Azure Application Insights」が
     **チェックされていない**ことを確認する (課金に関わります)
1. **4 Resource Collection** … **Enable Resource Collection** は ON のまま
   (何を集める設定なのか、課金に影響しないのかは下記)
1. **Create Configuration** を押す

#### なぜ `az` コマンドを実行しないのか

画面に出るコマンドは、**アプリ登録を手作業で用意した人向け**の案内です。
この教材では [datadog-identity.tf](../terraform/datadog-identity.tf) の
`azuread_application_federated_identity_credential` が、
まったく同じ `issuer` / `subject` / `audiences` を持つ資格情報を手順 3 で既に作っています。

実行しても、同じ `issuer` + `subject` の重複として失敗するだけです。
**Verify Credential が緑になること自体が、Terraform の設定が正しかったことの確認**になります。

#### Resource Collection とは何か (ON のままでよい理由)

名前が紛らわしいですが、**メトリクスとは別の話**です。

| | 集めるもの | 対応するフィールド |
| --- | --- | --- |
| Metric Collection | Azure Monitor の**数値** (CPU、API コール数…) | `metrics_enabled` |
| **Resource Collection** | リソースの**構成情報** (種類、場所、タグ、設定内容) | `resource_collection_enabled` |

Datadog の表現では *"configuration information from your Azure resources"* です。
「どんなリソースが、どこに、どんな設定で存在するか」の目録を作ります。

これが効くのは次の場面です。

- **Resource Catalog** — インフラのリソース一覧。メタデータや関連性を横断で見る
- **`azure.*.count` メトリクス** — 「Key Vault が 1 個あって正常」を表す、
  この教材で最初に出てくるメトリクス
- Cloud Security Management (CSPM) や Cloudcraft の構成図 (どちらも別途有効化が必要)

**OFF にすると `azure.keyvault_vaults.count` が出なくなります。**
手順 5 で最初に確認するメトリクスがこれなので、この教材では ON が前提です。

#### Resource Collection は課金に影響するか

**しません。** 調べた範囲では、Datadog 側・Azure 側のどちらにもコストが乗りません。

| | 根拠 |
| --- | --- |
| **Datadog 側** | 課金対象として挙げられているのは **VM と App Service Plan のノードだけ**。構成情報の収集は課金項目に含まれない |
| **Azure 側** | 構成情報は Azure Resource Manager (ARM) から取得する。**ARM の API コールには課金メーターが無い** (レート制限はあるが従量課金ではない) |

> **AWS の注意書きに引きずられないでください。**
> Datadog の Resource Catalog のドキュメントには
> *"Enabling resource collection can impact your AWS CloudWatch costs"*
> という警告があります。これは **CloudWatch の API コールが従量課金**だからで、
> **Azure には当てはまりません。**
> Azure 側で課金されうるのは Azure Monitor の**メトリクス API** のほうで、
> そちらは Resource Collection ではなく Metric Collection が使います
> ([Lab 3 の 3-5](05-lab3-scope.md))。
>
> **CSPM とは別物です。** `cspm_enabled` を true にすると
> Cloud Security Management の対象になり**別 SKU の課金**が発生しますが、
> これは `resource_collection_enabled` とは独立したフラグです。
> Resource Collection を ON にしただけでは CSPM は有効になりません。

#### なぜ Automute を OFF にするのか

Automute は「Azure VM の計画停止中にモニターを黙らせる」機能です。
この Lab に VM はないので動作には影響しませんが、
手順 4-A が送る `automute: false` と揃えておかないと、
A と B で作った設定を見比べたときに差分が出て混乱します。

#### なぜ 101 個すべて ON のままにするのか

ここが `resource_provider_configs` の GUI 版で、[Lab 3](05-lab3-scope.md) の主題そのものです。
既定の「全プロバイダー ON」は、手順 4-A が送るペイロードと同じ状態
(`metrics_enabled_default: true` / `resource_provider_configs: []`) を意味します。
いま絞ってしまうと、Lab 3 の「絞る前と絞った後を比べる」演習が成立しません。

ただし「どうせ何も集まらないから無害」ではありません。
**サブスクリプションに他のリソースがあれば、そのメトリクスもすべて集まります。**
この教材の検証環境 (既存リソースのあるサブスクリプション) では、Key Vault のほかに
Cosmos DB / Storage / Network / Log Analytics / Automation など
27 種類のサービスのメトリクス (合計 102 種類) が届きました。

これが [Lab 3](05-lab3-scope.md) で扱う「ノイズ」と「課金」の正体です。
Lab 1 ではあえてこの状態を体験してから、Lab 3 で絞り込みます。
学習用に新規作成したサブスクリプションなら、届くのは Key Vault の分だけです。

#### GUI の項目と API フィールドの対応

| GUI の項目 | `POST /api/v1/integration/azure` のフィールド |
| --- | --- |
| Tenant ID | `tenant_name` |
| Client ID | `client_id` |
| Authentication → Secretless Auth | `secretless_auth_enabled: true` |
| Enable Automute | `automute` |
| Enable Metric Collection | `metrics_enabled` |
| Filter metrics by resource provider | `metrics_enabled_default` / `resource_provider_configs` |
| Enable Resource Collection | `resource_collection_enabled` |

#### 登録後に CLI で確認する

GUI で登録した内容も、CLI からそのまま読めます。

```bash
cd "$(git rev-parse --show-toplevel)/datadog/metrics"
source scripts/00-env.sh
./scripts/dd-azure-list.sh
```

次の 4 つを確認してください。

| フィールド | 期待値 |
| --- | --- |
| `secretless_auth_enabled` | `true` |
| `custom_metrics_enabled` | `false` |
| `automute` | `false` |
| `errors` | `[]` |

`custom_metrics_enabled` は、GUI では
**Metric Collection → Advanced Configuration → 最下部の Custom Metrics**
にある「Collect custom metrics from Azure Application Insights」チェックボックスです。
**チェックが外れていること**を確認してください
(なぜ外しておくのかは [Lab 3 の 3-5](05-lab3-scope.md) で詳しく扱います)。

なお、手順 4-A (CLI) で登録した場合も、設定内容はすべて GUI に反映されます。

### 登録後の GUI 確認

Configuration タブを再読み込みすると、登録したアプリ登録が一覧に出ます。

- ステータスが **`CONNECTED`** になっているか
- Authentication が **`Secretless`** (または同等の表示) になっているか
- 監視対象サブスクリプションの選択を求められたら、
  Terraform で `Monitoring Reader` を付けたサブスクリプションを選ぶ
  (すでに選択済みで表示されることもあります)

---

## 手順 5. メトリクスが届くのを待って確認する

**ここで 5〜10 分待ちます。** 焦って設定を変えないでください。

### CLI で確認する

```bash
./scripts/dd-check-metrics.sh list
```

Key Vault については、次のようなメトリクス名が並び始めます。

```text
  azure.keyvault_vaults.availability
  azure.keyvault_vaults.count
  azure.keyvault_vaults.saturation_shoebox
  azure.keyvault_vaults.service_api_hit
  azure.keyvault_vaults.service_api_latency
  azure.keyvault_vaults.service_api_result
  azure.usage.*
```

まず出るのは **`azure.keyvault_vaults.count`** です。
これは「Key Vault が 1 個あって正常です」という Datadog 独自のメトリクスで、
API コールがなくても出ます。**これが出れば接続は成功しています。**

> `azure.*.count` は Azure Monitor のメトリクスではなく、
> Datadog がリソース一覧 API と Resource Health プロバイダーから作るものです。
> `count` だけ出ない場合は
> [第 7 章 7-6-2](07-troubleshooting.md) を参照してください
> (`Microsoft.ResourceHealth` の登録が必要です)。
>
> `azure.usage.*` も出ますが、これは Azure の利用状況メトリクスで、
> この教材では使いません。

### GUI で確認する

1. 左メニュー **Metrics** → **Explorer**
1. クエリ欄には既定で **`system.cpu.user`** が入っています。
   **これを消して** `azure.keyvault_vaults` と入力し、候補から
   `azure.keyvault_vaults.count` を選ぶ
1. 右側の `from` に `name:kv-ddstudy-xxxxxx` を入れて自分の Vault に絞る

> **最初のつまずきポイント**: `system.cpu.user` は Datadog Agent が
> ホストから送る CPU メトリクスです。この教材では Agent を入れないので、
> **このまま待っても永遠にグラフは空のまま**です。必ず入力し直してください。

値 `1` の直線が表示されれば成功です。

### メトリクス名が分からないときの探し方

「`azure.keyvault_vaults` という名前を知らないと検索できない」——
ここは実際につまずきやすいところです。手は 3 つあります。

| 方法 | やり方 | 向いている場面 |
| --- | --- | --- |
| **部分一致で引く** | Explorer のクエリ欄に `keyvault` とだけ入力する。前方一致でなくても候補に出る | 名前をうろ覚えのとき |
| **届いているものを全部出す** | `./scripts/dd-check-metrics.sh list` | **確実。実際に届いているものだけが出る** |
| **Catalog で探す** | Metrics → **Catalog** でメトリクスを検索し、説明やタグを読む | 意味を確認したいとき |

迷ったら 2 番目です。GUI の候補一覧は「Datadog が知っているメトリクス名」を出しますが、
`dd-check-metrics.sh list` は「**自分の環境に実際に届いたもの**」だけを出すので、
設定が効いているかの答え合わせも同時にできます。

> Azure のリソースタイプからメトリクス名を**推測する規則**もあります
> (`Microsoft.KeyVault/vaults` → `azure.keyvault_vaults`)。
> 例外もあるので、[Lab 2 の 2-4「名前空間の構造を読む」](04-lab2-paas.md)
> でまとめて扱います。

### タグで絞り込む・分解する

Azure のメトリクスには、リソースを特定するためのタグが付いています。
`from` の候補一覧を開くか、グラフ右上の **Export** → **Download as CSV** で確認できます。

```text
name:kv-ddstudy-xxxxxx              resource_id:/subscriptions/...
resource_group:rg-ddstudy-datadog   region:japaneast
subscription_id:...                 subscription_name:...
type:...   kind:...   status:...    cloud_provider:azure

env:study  managed_by:terraform  purpose:datadog-azure-metrics-lab
```

最後の行は **Terraform で付けた Azure タグがそのまま来ている**ものです
([第 0 章 0-3](00-overview.md) で説明した挙動)。

#### 2 つの欄を使い分ける

Explorer のクエリ行には、役割の違う欄が 2 つあります。ここを取り違えやすいです。

| 欄 | 役割 | 入れるものの例 |
| --- | --- | --- |
| **`from`** (everywhere) | **絞り込み**。対象のリソースを減らす | `resource_group:rg-ddstudy-datadog` |
| **`sum by`** (everything) | **分解**。リソースごとに線を分ける | `name` |

CLI では 1 本のクエリにまとめて書きます。

```text
sum:azure.keyvault_vaults.count{resource_group:rg-ddstudy-datadog} by {name}
                               └──── from に相当 ────┘        └ sum by に相当 ┘
```

#### 絞り込みの書き方

| やりたいこと | 書き方 |
| --- | --- |
| 1 つの値に絞る | `{resource_group:rg-ddstudy-datadog}` |
| 複数のどれか (OR) | `{resource_group IN (rg-a,rg-b)}` |
| 除外する | `{!resource_group:rg-terraform-dev}` |
| 別のキーと組み合わせる (AND) | `{resource_group:rg-ddstudy-datadog,env:study}` |
| 絞らない (全リソースの合計) | `{*}` |

> **カンマは AND です。** 同じキーをカンマで並べると
> 「両方に同時に属するリソース」を探すことになり、結果は 0 件になります。
>
> ```text
> ❌ {resource_group:rg-a,resource_group:rg-b}   → 0 件
> ✅ {resource_group IN (rg-a,rg-b)}             → 2 つ分
> ```

#### 演習: リソースグループで絞り、Vault 名ごとに表示する

**共有サブスクリプションを使っている場合、`{*}` のままでは他の案件の
Key Vault まで混ざります。** 実際に確かめてみましょう。

> 以降 `rg-ddstudy-datadog` と書いている箇所は、`terraform.tfvars` の
> `prefix` を既定の `ddstudy` から変えた場合は読み替えてください。
> 正確な名前はこれで取れます。
>
> ```bash
> terraform -chdir=terraform output -raw resource_group_name; echo
> ```
>
> この教材のスクリプトは、この値を自分で解決してクエリに埋め込みます
> (`_common.sh` の `lab_scope`)。手で書き換える必要があるのはドキュメント中の
> コマンドをコピーして使うときだけです。

1. 絞り込まない状態を見る

   ```bash
   ./scripts/dd-check-metrics.sh query 'sum:azure.keyvault_vaults.count{*}'
   ```

   値が `1` より大きければ、サブスクリプションに Key Vault が複数あります。
   `{*}` は**全部を合計した 1 本の線**なので、内訳が見えません。

1. リソース名で分解する

   ```bash
   ./scripts/dd-check-metrics.sh query 'sum:azure.keyvault_vaults.count{*} by {name}'
   ```

   `scope` が `name:...` ごとに分かれます。ここで**自分のもの以外**が出てくるはずです。

1. リソースグループで絞り込む

   ```bash
   ./scripts/dd-check-metrics.sh query \
     'sum:azure.keyvault_vaults.count{resource_group:rg-ddstudy-datadog} by {name}'
   ```

   `series_count` が `1` になり、`scope` が次のようになれば成功です。

   ```text
   name:kv-ddstudy-xxxxxx,resource_group:rg-ddstudy-datadog
   ```

1. GUI で同じことをする

   1. Metrics → **Explorer** でメトリクスに `azure.keyvault_vaults.count` を選ぶ
   1. **`from`** に `resource_group:rg-ddstudy-datadog` を入力
   1. **`sum by`** に `name` を入力
   1. 凡例が `name:kv-ddstudy-xxxxxx` の 1 本だけになることを確認

> **これは「表示」を絞っただけです。**
> Datadog は裏で全リソースを集め続けており、課金も減りません。
> **収集そのもの**を止める方法は [Lab 3](05-lab3-scope.md) で扱います。

<details>
<summary>何も出てこない場合</summary>

[第 7 章 トラブルシューティング](07-troubleshooting.md) に切り分け手順をまとめてあります。
まず試すのはこの 2 つです。

```bash
# Datadog 側にエラーが記録されていないか
./scripts/dd-azure-list.sh | jq '.[].errors'

# ロール割り当てが本当に効いているか
az role assignment list \
  --assignee "$(terraform -chdir=terraform output -raw datadog_client_id)" -o table
```

</details>

---

## 手順 6. メトリクスを「動かす」

`count` は出ましたが、`service_api_hit` はまだ 0 か無反応のはずです。
Key Vault の API 系メトリクスは、**データプレーン API を叩いたときだけ**値が出ます。

叩いてみましょう。

```bash
./scripts/gen-keyvault-traffic.sh 60
```

このスクリプトは `secret list` / `key list` / `certificate list` という
**読み取り API だけ**を 60 周 (計 180 コール) 実行します。
シークレットは 1 つも作りませんし、保存もしません。

2〜10 分待ってからグラフを見ます。

```bash
./scripts/dd-check-metrics.sh query 'sum:azure.keyvault_vaults.service_api_hit{resource_group:rg-ddstudy-datadog}'
```

GUI の Metrics Explorer で見るなら:

| メトリクス | 見え方 |
| --- | --- |
| `azure.keyvault_vaults.service_api_hit` | **棒が立つ。** 叩いた回数ぶん跳ね上がる |
| `azure.keyvault_vaults.service_api_latency` | 数ミリ秒〜数十ミリ秒の値が出る |
| `azure.keyvault_vaults.availability` | `100` のまま (全部成功しているので) |
| `azure.keyvault_vaults.service_api_result` | `statuscode` タグ別の内訳が見える |

**ここが Lab 1 のクライマックスです。**
自分がターミナルで叩いた API が、Azure Monitor を経由して Datadog のグラフになる。
この一連の経路が通ったことを目で確認してください。

> **応用: 失敗もメトリクスになる**
>
> `service_api_result` を `statuscode` で分けて見ると、
> 403 や 404 もカウントされていることがわかります。
> 「権限のない誰かが Key Vault を触ろうとしている」の検知に使えるわけです。
>
> 試すなら、存在しないシークレットを取得してみてください。
>
> ```bash
> az keyvault secret show --vault-name "$(terraform -chdir=terraform output -raw key_vault_name)" \
>   --name does-not-exist 2>/dev/null || echo "失敗しました (これが狙い)"
> ```

---

## 手順 7. 振り返り

ここまでで、あなたは次を作りました。

```text
✅ 監視対象の Azure リソース               (Terraform)
✅ Datadog 用のアプリ登録                  (Terraform)
✅ パスワードを使わない信頼関係 (OIDC)       (Terraform)
✅ 読み取り専用のロール割り当て              (Terraform)
✅ Datadog 側のインテグレーション登録        (CLI / GUI)
✅ メトリクスの到達確認                     (CLI / GUI)
```

そして、**どこにもパスワードがありません**。

もう一度確認してみてください。

```bash
# 空であることを確認
az ad app credential list \
  --id "$(terraform -chdir=terraform output -raw datadog_client_id)" -o table

# Terraform の state にもシークレットは入っていない
if grep -q "client_secret" terraform/terraform.tfstate; then
  echo "⚠ state に client_secret が含まれています"
else
  echo "✅ state に client_secret は存在しません"
fi
```

---

## Lab 1 の確認クイズ

1. なぜ Terraform を実行する「前」に Datadog UI を見る必要があったのですか？
1. `azure.keyvault_vaults.count` と `azure.keyvault_vaults.service_api_hit` の違いは何ですか？
1. `custom_metrics_enabled` を `false` にした理由は何ですか？
1. Terraform で付けた `env = "study"` タグは、Datadog でどう使えますか？
1. Key Vault を作っただけでは `service_api_hit` が出ないのはなぜですか？

<details>
<summary>答え</summary>

1. Azure 側に置くフェデレーション資格情報の `issuer` / `subject` は Datadog が決めた値なので、Terraform のコードに入れるには先に取得する必要があります。
1. `count` は Datadog がリソース一覧 API から独自に作るメトリクスで、リソースの存在と正常性を表します。API コールがなくても出ます。`service_api_hit` は Azure Monitor のメトリクスで、データプレーン API を叩いた回数です。
1. Application Insights のカスタムメトリクスまで取り込むと、Datadog 側でカスタムメトリクスとして課金される可能性があるためです。
1. `env:study` というタグでメトリクスを絞り込めます。ダッシュボードのテンプレート変数やモニターのスコープにも使えます。
1. Key Vault の API 系メトリクスは、データプレーン API (シークレットやキーの読み書き) が発生したときにだけ記録されるためです。

</details>

---

前 ← [第 2 章 Secretless Auth](02-secretless-auth.md) ／
次 → [Lab 2: 監視対象の PaaS を増やす](04-lab2-paas.md)

> **ここで中断する場合**: 課金はほぼ発生しませんが、
> 使わないなら [第 8 章 後片付け](08-cleanup.md) で消しておくと安心です。
> Lab 2 に進むなら、消さずにそのまま残してください。
