# Lab 2: Azure の本物のログを Datadog に流す

> ゴール: Azure Key Vault の AuditEvent が Datadog の Log Explorer に現れるまでを通す。
> そのとき Azure 側に何が建ち、誰が診断設定を付けたのかを自分の目で確認する。
> あわせて、個人情報を Datadog に送る前に消す方法を身につける。
>
> 前提: [Lab 1](03-lab1-http-intake.md) が完了していること。
> Azure サブスクリプションと [第 1 章 1-6](01-prerequisites.md) の 5 つのロールが必要。
>
> 所要時間: 60 分 (うち待ち時間 25 分以上)

---

## この Lab で作るもの

**誰が何を作るか**を線で区別して見てください。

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

# -n は「既存ファイルを上書きしない」。第 1 章 1-8 でコピー済みなら何も起きない
cp -n terraform.tfvars.example terraform.tfvars
# → subscription_id を埋める
```

`terraform.tfvars` で確認するのは次の 3 項目です (タグフィルタはキーと値で 1 組)。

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

`plan` の末尾が `Plan: 4 to add, 0 to change, 0 to destroy.` になります。
次を確認してください。

| 確認すること | なぜ |
| --- | --- |
| **`4 to add`** だけ。リソースグループ / Key Vault / ロール割り当て / `random_string` | 診断設定も Storage も Container Apps も**含まれない** |
| `azurerm_monitor_diagnostic_setting` が**出てこない** | Datadog が付けるので Terraform では書かない |
| `azuread_application` が**出てこない** | ログにアプリ登録は不要 |
| Key Vault の `tags` に `dd_log_forward = "true"` がある | 転送対象の判定材料 |

> [!NOTE]
> `plan` の冒頭に出る `data.azurerm_client_config` と `data.azurerm_subscription` は
> **data source で、読み取るだけなので作成数には入りません**。
> `Reading... / Read complete` と表示されて終わりです。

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

**どのタグで絞るかを決めること自体が設計作業です。**

---

## 手順 3. Datadog UI から転送をセットアップする

対象が意図したものだけだと確認できたら、進みます。

> [!WARNING]
> **`Configure Log Forwarding` は、アプリ登録が 0 件だと表示されません。**
>
> Integrations → Azure を開いて `Add New App Registration` と
> `Documentation` しか無い場合は、まだアプリ登録が 1 つもない状態です。
> このときボタンは存在しません。
>
> ログの転送そのものにアプリ登録は不要ですが
> ([第 0 章 0-2](00-overview.md))、**Datadog UI の導線がこのタイル上にある**ため、
> 先にアプリ登録を 1 つ作る必要があります。
>
> ```bash
> # アプリ登録とサービスプリンシパルを作る。ロールは付けない
> APP_ID=$(az ad app create --display-name "datadog-azure-integration-study" \
>   --sign-in-audience AzureADMyOrg --query appId -o tsv)
> az ad sp create --id "$APP_ID" -o none
>
> echo "Tenant ID : $(az account show --query tenantId -o tsv)"
> echo "Client ID : $APP_ID"
> ```
>
> この 2 つを Datadog UI の `Add New App Registration` に登録すると、
> `Configure Log Forwarding` が現れます。
>
> 続けて `Monitoring Reader` を割り当ててください。
>
> ```bash
> SP_ID=$(az ad sp list --filter "appId eq '$APP_ID'" --query '[0].id' -o tsv)
> az role assignment create --assignee-object-id "$SP_ID" \
>   --assignee-principal-type ServicePrincipal \
>   --role "Monitoring Reader" \
>   --scope "/subscriptions/$(az account show --query id -o tsv)"
> ```
>
> **ロールとログ転送の関係は、実機で次のとおり確認しました。**
>
> | 項目 | ロール無し | ロール有り |
> | --- | --- | --- |
> | `Configure Log Forwarding` の表示 | 出る | 出る |
> | `Select Subscriptions` の一覧 | **出る** | 出る |
> | ログの転送 | **動く** | 動く |
> | **アプリ登録の状態** | **Error** (下記) | 正常 |
> | メトリクス収集 | されない | される |
>
> ログ転送だけならロールは要りません。一覧は Cloud Shell で実行する
> スクリプトがあなたの資格情報で列挙したものを送っており、
> アプリ登録の権限とは無関係だからです。
>
> ただしロールが無いと、アプリ登録の詳細画面に次のエラーが出ます。
>
> ```text
> No subscriptions are accessible.
> Please assign the "Monitoring Reader" role over at least one subscription.
> ```
>
> 動作に支障はありませんが、エラー表示を放置すると
> 本当の異常を見落とします。付けておくことを勧めます。
>
> 認証を secretless にする場合は、登録画面に出る `Issuer` と `Subject` を
> Azure 側のフェデレーション資格情報として追加します。手順は
> [メトリクス教材の Lab 1 手順 1](../../metrics/docs/03-lab1-keyvault.md) と同じです。
> メトリクス教材を実施済みなら、そのアプリ登録をそのまま使えます。
>
> **この表示条件は公式に文書化されていません。** 実機で確認した挙動です。

### 操作手順

1. Datadog UI → **Integrations** → **Microsoft Azure**
   (<https://app.datadoghq.com/integrations/azure>)
1. **Configuration** タブ → **[Configure Log Forwarding]** をクリック
1. **Configure Log Forwarder** の画面が開く
1. **Setup script** の内容を確認する (後述)
1. **[Copy]** でコピーし、**Azure Cloud Shell** を **bash モード**で開いて貼り付けて実行する
1. ⚠ **実行したまま終了させない。** スクリプトは動かしたままブラウザのタブに戻る
1. 右上のバッジが **`NOT CONNECTED`** から接続済みに変われば成功
1. **Select Subscriptions** に一覧が出るので、対象を ON にする
   (**Subscriptions** と **Management Groups** の 2 つのタブがある)
1. ON にすると **Configure Log Forwarder** と **Log Filtering** が現れる
1. ⚠ **Log Filtering の `Filter logs by tags` に手順 2 の値を入れる**

### Setup script が何をするのか

貼り付けるコマンドは 1 行ですが、中身を読んでおいてください。

```bash
if [[ "$(curl -s -o data 'https://raw.githubusercontent.com/DataDog/integrations-management/main/azure/integration_quickstart/dist/azure_log_forwarding_quickstart.pyz' -w '%{http_code}')" == 2* ]]; then \
  DD_API_KEY=<あなたのキー> DD_APP_KEY=<あなたのキー> DD_SITE="<あなたのサイト>" \
  WORKFLOW_ID=<画面ごとに変わる ID> python data; \
else cat data; fi; rm -f data
```

| 要素 | 意味 |
| --- | --- |
| `.pyz` | Python の zipapp。Datadog の公式リポジトリ `DataDog/integrations-management` から取得する |
| `DD_API_KEY` + **`DD_APP_KEY`** | **両方が埋め込まれる。** フォワーダーのセットアップにはアプリケーションキーも要る |
| `WORKFLOW_ID` | このブラウザタブとの紐付け。スクリプトを動かしたままにすると画面に結果が返る |
| `python data` | ダウンロードした zipapp をそのまま実行する |

### 貼り付ける前の注意

> [!WARNING]
> **キーが Cloud Shell の履歴に残ります。**
>
> このコマンドは API キーとアプリケーションキーを平文で含みます。
> Cloud Shell のシェル履歴に残るので、共用環境では実行後に
> `history -c` などで消すか、第 8 章でキーをローテーションしてください。
>
> また、インターネットから取得したコードをそのまま実行する形です。
> 取得元が `raw.githubusercontent.com/DataDog/...` であることを
> 貼り付ける前に必ず確認してください。

### 接続後に出る設定項目

サブスクリプションのトグルを ON にすると、下に 2 つのセクションが現れます。
**ON にするまで表示されない**ので、最初の画面に無くても慌てないでください。

#### 2. Configure Log Forwarder

| 項目 | 必須 | 入力する値 |
| --- | --- | --- |
| Resource group name | ✅ | 既定の `datadog-log-forwarding` でよい。コントロールプレーンの置き場 |
| Control plane subscription | ✅ | ログを集めるサブスクリプション |
| Control plane region | ✅ | **ログを出すリソースと同じリージョン**を選ぶ |

#### 3. Log Filtering

| 項目 | 必須 | 入力する値 |
| --- | --- | --- |
| **Filter logs by tags** | 任意 | ⚠ **`dd_log_forward:true`** |
| Logs PII filtering | 任意 | 空のまま (後述) |

> [!WARNING]
> **`Filter logs by tags` は「任意」と表示されますが、空欄にしないでください。**
>
> 空欄だと、選んだサブスクリプションの**対応リソースすべて**が対象になります。
> 実環境では一瞬で数十件に広がります。
>
> ```bash
> # 入力する値はここで取れる
> terraform -chdir=terraform output -raw datadog_log_forwarding_tag_filter
> ```
>
> 手順 2 の `az-forward-preview.sh` で確認した件数と、
> ここに入れる値が一致していることを確かめてください。

##### PII のマスキング

> [!NOTE]
> **Logs PII filtering** は、転送前に正規表現で個人情報を伏せ字にする機能です。
> RE2 形式の正規表現と置換文字列を YAML で書きます。
>
> ```yaml
> redact_ip_address:
>   pattern: '[0-9]{1,3}.[0-9]{1,3}.[0-9]{1,3}.[0-9]{1,3}'
>   replacement: 'x.x.x.x'
> ```
>
> **Datadog に送る前に落とせる**のが利点で、取り込んでから
> パイプラインで消すのとは違い、元の値がどこにも残りません。
> この教材では使いませんが、実務では検討に値します。

##### 画面の表示上の誤り

> [!NOTE]
> セクション 3 の説明文が「Select the subscriptions or management groups...」と
> セクション 1 と同じ文言になっています。Datadog 側の表示上の誤りで、
> 実際にはタグと PII の設定です。

### UI の文言が変わっている場合

Datadog の UI は変わります。実際、ボタンは `Configure Log Forwarding`、
遷移先の画面名は `Configure Log Forwarder` と表記が揺れています。
見つからないときは次のキーワードで探してください。

- `Configure Log Forwarding` / `Configure Log Forwarder`
- `Automated Log Forwarding`

作られるリソースの名前 (`ddlogstorage` で始まる Storage) は
変わりにくいので、確認の手がかりになります。

### ARM テンプレート経路もある

Datadog UI は ARM テンプレートへのリンクも提示します。
Azure Portal で実行する経路です。

> [!WARNING]
> **ARM テンプレート経路は管理グループの権限を要求します。**
>
> 公式の前提条件に
> "You must have permission on the management group to deploy automated
> log forwarding with the ARM template" と明記されています。
> デプロイ画面でも管理グループの選択が必須項目になります。
>
> 個人の学習用サブスクリプションでは持っていないことが多いので、
> この教材は Cloud Shell 経路を本線にしています。

先に使えるかどうかを確かめられます。

```bash
az account management-group list -o table
```

次のエラーが出たら、ARM テンプレート経路は使えません。Cloud Shell 経路に進んでください。

```text
(AuthorizationFailed) The client '...' does not have authorization to perform
action 'Microsoft.Management/managementGroups/read' over scope
'/providers/Microsoft.Management' or the scope is invalid.
```

> [!NOTE]
> **Entra ID の全体管理者でも、既定では管理グループを操作できません。**
> Azure RBAC と Entra ID のロールは別系統だからです。
> Entra ID のプロパティで「Azure リソースのアクセス管理」を有効にすると
> ルート管理グループの User Access Administrator に昇格できますが、
> テナント全体に影響する操作です。学習目的だけで有効にしないでください。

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

```bash
./scripts/az-forwarder-show.sh
```

リソースグループ `datadog-log-forwarding` に **10 個**建ちます。

| リソース | 名前の例 | 役割 |
| --- | --- | --- |
| Container Apps Environment | `dd-log-forwarder-env-<CP>-<region>` | ジョブの実行環境 |
| Log Analytics | `workspace-datadoglogforwarding****` | **フォワーダー自身のコンテナログ**の出力先 |
| Container Apps job | `resources-task-<CP>` | リソースを列挙する |
| Container Apps job | `diag-settings-task-<CP>` | **診断設定を付ける** |
| Container Apps job | `scaling-task-<CP>` | フォワーダーをスケールする |
| Container Apps job | `deployer-task-<CP>` | フォワーダーをデプロイする |
| **Container Apps job** | **`dd-log-forwarder-<FW>`** | **ログを Datadog に送る本体** |
| Storage Account | `lfostorage<CP>` | コントロールプレーンの状態。コンテナは `control-plane-cache` |
| Storage Account | `ddlogstorage<FW>` | **あなたのリソースログの中継地点**。コンテナは `dd-forwarder` |
| マネージド ID | `runInitialDeployIdentity` | 初回デプロイでジョブを起動するためだけの ID |

### 名前のサフィックスが 2 系統ある

ランダムな接尾辞は 2 種類あり、これが構造を表しています。

| 系統 | 付くもの | 意味 |
| --- | --- | --- |
| `<CP>` (例: `4c3e1761fafe`) | 環境 / 4 つのタスク / `lfostorage` | **コントロールプレーン**。1 組だけ |
| `<FW>` (例: `f1a0aeedb749`) | `dd-log-forwarder` / `ddlogstorage` | **フォワーダー**。リージョンごとに 1 組 |

別リージョンにログを出すリソースを作ると、`<FW>` 系が
**もう 1 組増えます**。リージョンを散らすと固定費が増えるのはこのためです。

> [!IMPORTANT]
> **Storage Account は 2 つ建ちます。役割がまったく違うので混同しないでください。**
>
> | | `ddlogstorage*` | `lfostorage*` |
> | --- | --- | --- |
> | 中身 | **あなたのログ** | コントロールプレーンの状態 |
> | コンテナ | `dd-forwarder` | `control-plane-cache` |
> | 診断設定の転送先 | ✅ こちら | ❌ |
>
> 第 8 章で中身を確認するのは `ddlogstorage*` のほうです。

### Log Analytics が付いてくる理由

> [!NOTE]
> **Log Analytics ワークスペースは Azure 側の都合で付いてきます。**
>
> Container Apps Environment はログ出力先を必須で要求するため、
> フォワーダー自身の標準出力の置き場として作られます。
> Datadog の設計判断ではありません。
>
> 既定は **PerGB2018 (従量課金) / 保持 30 日 / 日次上限なし**です。
> 「ログ転送の仕組みが、自分のログで Azure Monitor に課金する」構図になるので、
> 長期運用するなら上限の設定を検討してください。

### 誰が Azure を操作しているのか

**公式ドキュメントに記載がない部分です。** 実機で調べると次のようになっていました。

| ジョブ | 周期 | ID | ロール | スコープ |
| --- | --- | --- | --- | --- |
| `resources-task` | 5 分 | SystemAssigned | `Monitoring Reader` | サブスクリプション |
| `diag-settings-task` | 5 分 | SystemAssigned | `Monitoring Contributor` | サブスクリプション |
| | | | `Reader and Data Access` | RG 限定 |
| `scaling-task` | 5 分 (3 分ずれ) | SystemAssigned | `Contributor` | RG 限定 |
| `deployer-task` | 30 分 | SystemAssigned | `Container Apps Jobs Contributor` | RG 限定 |
| **`dd-log-forwarder`** | **1 分** | **なし** | **なし** | ― |
| `runInitialDeployIdentity` | ― | UserAssigned | `ContainerAppStartRole<CP>` | RG 限定 |

> [!IMPORTANT]
> **ロールは「ジョブごとのマネージド ID」に付きます。**
> Datadog のアプリ登録には付きません。
> [第 1 章 1-6](01-prerequisites.md) に挙げた 5 つのロールは、
> あなたが手で付けるものではなく、**セットアップが自動で割り当てるもの**です。
> あなたに必要なのは「それらを割り当てられる権限」のほうです。

#### フォワーダー本体に ID が無いこと

> [!NOTE]
> `dd-log-forwarder` の Identity は `None` です。
> Azure RBAC を使わず、Storage の接続情報と Datadog の API キーだけで動きます。
>
> **「ログは API キーで push する」が実装レベルで確認できる場所です。**
> もしフォワーダーが Datadog のアプリ登録を使っていたら、
> ここに ID とロールが付いていたはずです。

#### スコープの絞られ方

> [!NOTE]
> **サブスクリプション全体に効くのは読み取り系だけです。**
>
> `Contributor` と `Container Apps Jobs Contributor` は
> 自分のリソースグループに限定されています。
> サブスクリプションスコープなのは `Monitoring Reader` と
> `Monitoring Contributor` (診断設定の付与に必須) の 2 つだけです。

### フォワーダーの中身を覗く

`dd-log-forwarder` が毎分何をしているかは、実際に観測できます。

#### コンテナの定義

```bash
RG=datadog-log-forwarding
JOB=$(az containerapp job list -g "$RG" --query "[?starts_with(name,'dd-log-forwarder')].name | [0]" -o tsv)

az containerapp job show -g "$RG" -n "$JOB" --query '{
  image:properties.template.containers[0].image,
  cpu:properties.template.containers[0].resources.cpu,
  memory:properties.template.containers[0].resources.memory,
  timeout:properties.configuration.replicaTimeout
}' -o json

# 環境変数は名前だけ見る (値にキーが入っている)
az containerapp job show -g "$RG" -n "$JOB" \
  --query 'properties.template.containers[0].env[].name' -o tsv
```

| 項目 | 値 |
| --- | --- |
| イメージ | `datadoghq.azurecr.io/forwarder:latest` |
| リソース | 2 CPU / 4 GiB |
| 環境変数 | `AzureWebJobsStorage` / `DD_API_KEY` / `DD_SITE` / `CONTROL_PLANE_ID` / `CONFIG_ID` ほか |

設定を追加すると環境変数が増えます。**UI の設定がここに反映されたかで、
フォワーダーに届いたかを確認できます**。

| 環境変数 | 対応する設定 |
| --- | --- |
| `PII_SCRUBBER_RULES` | Logs PII filtering (手順 8) |
| `DD_TELEMETRY` | フォワーダー自身のメトリクス送信 |
| `SPLIT_VNET_FLOW_TUPLES` | VNet フローログの分割 |
| `SPLIT_NSG_FLOW_TUPLES` | NSG フローログの分割 |
| シークレット | `storage-connection-string` / `dd-api-key` |

> [!IMPORTANT]
> **Storage へのアクセスは接続文字列 (共有キー) です。**
>
> 環境変数 `AzureWebJobsStorage` は Azure Functions の慣習名で、
> シークレット名も `storage-connection-string` です。
> マネージド ID は使っていません (ジョブの Identity は `None`)。
>
> つまり **`allowSharedKeyAccess: false` にはできません**。
> 共有キーはアーキテクチャ上の必須要件であり、設定の緩さではありません。
>
> 手動構成でプライベートエンドポイントを張っても、改善するのは
> **経路**であって**認証方式**ではない、というのが正確な理解です。

#### 実行ログ

フォワーダー自身のログは Log Analytics に入ります。

```bash
WS=$(az monitor log-analytics workspace list -g "$RG" --query '[0].customerId' -o tsv)

az monitor log-analytics query -w "$WS" --analytics-query "
ContainerAppConsoleLogs_CL
| where ContainerName_s contains 'forwarder'
| project TimeGenerated, Log_s
| order by TimeGenerated desc
| take 20
" -o table
```

```text
time="2026-12-15T07:42:20Z" level=info msg="Start time: ..."            run_id=1797320540
time="2026-12-15T07:42:21Z" level=info msg="Finished processing 0 logs" run_id=1797320540
time="2026-12-15T07:42:21Z" level=info msg="Run time: 94.709432ms"      run_id=1797320540
time="2026-12-15T07:42:21Z" level=info msg="Final time: ..."            run_id=1797320540
```

**1 分ごとに起動し、約 100 ミリ秒で終了する使い捨てのバッチ**です。
常駐プロセスではありません。`run_id` が実行ごとに振られるので、
1 回分の処理をこれで追えます。

`Finished processing N logs` が実際に送った件数です。
ログを発生させていなければ `0` が続きます。

### 送信対象の差分をどう判断しているか

**`cursors.json` にバイトオフセットを記録しています。**

```bash
ST=$(az storage account list -g "$RG" \
  --query "[?starts_with(name,'ddlogstorage')].name | [0]" -o tsv)

az storage blob list --account-name "$ST" --container-name dd-forwarder \
  --auth-mode login --query '[].name' -o tsv
```

```text
cursors.json
deadletterqueue.json
metrics_2026-12-15-07.json
```

`cursors.json` の中身は、blob ごとの「どこまで読んだか」です。

```json
{
  "insights-logs-auditevent/resourceId=/SUBSCRIPTIONS/.../VAULTS/KV-.../y=2026/m=12/d=15/h=07/m=00/PT1H.json": 18076
}
```

この数字は、その blob の**現在のバイト数と一致**します。

#### 処理の流れ

```text
1. insights-logs-auditevent/ 配下の blob を列挙
2. cursors.json の記録値と現在のサイズを比較
3. 差があれば、オフセット以降だけを範囲読み取り
4. Datadog へ送信
5. cursors.json を新しいサイズで更新
```

これが成立するのは、Azure の診断設定が
**1 時間ごとの `PT1H.json` に追記していく**形式だからです。

```text
.../y=2026/m=12/d=15/h=07/m=00/PT1H.json
```

ファイルは増える一方で書き換わらないので、
**サイズ = 読み取り済み位置**が成り立ちます。

#### この設計の帰結

| 性質 | 理由 |
| --- | --- |
| **冪等ではない** | カーソル更新前に落ちると再送になりうる (at-least-once) |
| 状態が Storage にある | ジョブは使い捨てでよい。常駐不要 |
| ライフサイクル 1 日削除と整合 | blob が消えればカーソルも無意味になるだけ |
| 順序は blob 単位 | 時間ごとに分かれるので大きな逆転は起きない |

`deadletterqueue.json` は**送信に失敗したログの退避先**です。
正常なら `[]` のままです。ログが届かないとき、ここが空でなければ
Datadog への送信そのものが失敗しています。

> [!NOTE]
> **手動構成の Storage は外部から読めません。**
>
> 同じ `az storage blob list` を手動構成の Storage に対して実行すると、
> こうなります。
>
> ```text
> ERROR: The request may be blocked by network rules of storage account.
> ```
>
> `publicNetworkAccess: Disabled` が効いている証拠です。
> 中身を見るには VNet 内から実行するか、一時的に自分の IP を許可します。

### 遅延の内訳

周期が分かると、ログが届くまでの時間を説明できます。

```text
Key Vault でログ発生
  ↓  診断設定が付いていれば即座に Storage へ
Storage (ddlogstorage*)
  ↓  dd-log-forwarder が 1 分ごとに読む
Datadog
```

定常状態で 2〜5 分かかるのはこの積み上げです。
初回に時間がかかるのは、`diag-settings-task` が 5 分周期で
まだ診断設定を付けていないからです。

### 確認したい 5 点

| 事実 | 意味 |
| --- | --- |
| 診断設定が**付いている** | 自分の Terraform には書いていない |
| 付けたのは **`diag-settings-task`** | SystemAssigned ID の `Monitoring Contributor` で付けている |
| 転送先は **Storage Account** | Event Hub ではない。公式が「コストのため」と明記 |
| フォワーダーが**リージョンごと**に建つ | リージョンを散らすと固定費が増える |
| 診断設定の上限は **5 件** | IaC と自動化が競合すると上限に当たる |

### Azure 側にログはどれだけ残るか

> [!NOTE]
> **Azure 側にログが残るのは 1 日だけです。**
>
> `ddlogstorage*` にはライフサイクル管理ポリシーが自動設定され、
> **作成から 1 日経った blob は削除**されます
> (`daysAfterModificationGreaterThan: 1`)。
>
> つまり Azure 側は中継地点として最小限しか保持しません。
> 長期保管したい場合は Datadog 側のアーカイブ (Lab 4 手順 8) を使います。

### 診断設定がまだ付いていない場合

> [!NOTE]
> コントロールプレーンの `diag-settings-task` は **5 分周期**なので、
> デプロイ直後は付いていません。数分〜十数分待ってから再実行してください。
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

### タグで探す

```bash
./scripts/dd-search-logs.sh recent 60
```

```text
=== 結果 (新しい順・最大 25 件) ===
  2026-12-15T07:42:53.897Z  [INFO]  azure  KeyResourceList (Success)  on kv-ddlogs-x3jjnu
  2026-12-15T07:42:53.893Z  [INFO]  azure  KeyList (Success)  on kv-ddlogs-x3jjnu
  2026-12-15T07:42:53.610Z  [INFO]  azure  SecretResourceList (Success)  on kv-ddlogs-x3jjnu
```

GUI なら Log Explorer の検索窓に、手順 2 で決めたタグをそのまま入れます。

```text
dd_log_forward:true
```

> [!WARNING]
> **フリーテキスト検索は効きません。**
>
> Azure の診断ログは **`message` (本文) が空**で届きます。
> 中身はすべて属性に入るため、Key Vault 名をそのまま検索窓に打っても
> **0 件**になります。実測で確認しました。
>
> | クエリ | 結果 |
> | --- | --- |
> | `kv-ddlogs-x3jjnu` (フリーテキスト) | **0 件** |
> | `dd_log_forward:true` (タグ) | ヒット |
> | `service:azure` (タグ) | ヒット |
> | `@resource_name:kv-ddlogs-x3jjnu` (属性) | ヒット |
>
> 「ログが届かない」と思ったら、まず**検索の書き方**を疑ってください。

#### Azure のタグがそのまま使える

> [!IMPORTANT]
> **Azure のタグが Datadog のタグになっています。**
>
> `terraform/main.tf` で付けた `dd_log_forward = "true"` が、
> そのまま `dd_log_forward:true` というタグとして検索に使えます。
> `env:study` も同様です。
>
> **タグ検索はファセットの定義が不要**なので、
> ファセットを作る前の Lab 2 の段階でも使えます。
> これが `log_scope()` がタグ検索を返す理由です。

### フォワーダーが付けるタグ

ログを 1 件開くと、Azure 由来のタグに加えてフォワーダー自身のタグが付いています。

| タグ | 意味 |
| --- | --- |
| `dd_log_forward:true` / `env:study` | **Azure のリソースタグがそのまま来る** |
| `dd_resource_key:/subscriptions/.../vaults/kv-...` | リソース ID (小文字化されている) |
| `service:azure` | ログのソース |
| `forwarder:lfo` | Log Forwarding Orchestrator 経由であること |
| `config_id:f1a0aeedb749` | **フォワーダーのサフィックスと一致** |
| `control_plane_id:4c3e1761fafe` | **コントロールプレーンのサフィックスと一致** |
| `client_id:...` | インテグレーションのアプリ登録 |
| `datadog.submission_auth:api_key` | **API キーで送られたことの記録** |

手順 4 で見たリソース名のサフィックスが、そのままタグに現れます。
複数のフォワーダーがあるとき、どれが送ったログかを判別できます。

`datadog.submission_auth:api_key` は、この教材の主張
「ログは API キーで push する」がログ自身に記録されたものです。

### 1 件開いて生スキーマと見比べる

ログを 1 件クリックして、属性ツリーを展開してください。
[第 2 章 2-5](02-log-anatomy.md) の生 JSON と見比べます。

確認すべきは次の点です。

| 確認すること | Lab 1 の「素の状態」 | Lab 2 の本物 |
| --- | --- | --- |
| `status` | `info` のまま (既定値) | **`resultType` から決まる** |
| `service` | 手で付けた文字列 | **`resourceId` から導出される** |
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

## 手順 8. PII を送る前に消す

手順 3 の `Log Filtering` にあった **Logs PII filtering** を使います。

### なぜ「送る前」なのか

個人情報を消す場所は 2 つあります。どちらを選ぶかで意味が変わります。

| | 消す場所 | 元の値は |
| --- | --- | --- |
| パイプラインのプロセッサ (Lab 3) | Datadog の中 | **Datadog に届いている**。取り込み課金も発生済み |
| **Logs PII filtering** | **Azure のフォワーダー** | **Azure の外に出ない** |

Lab 3 で学ぶパイプラインは**取り込み時に 1 回だけ走る**ので、
設定前に届いたログは元の形のまま残ります。
PII ではこれが致命的になります。消す前に届いた分も、
アーカイブに入った分も、そのままだからです。

**「後から消せばいい」が通用しないのが PII です。**

### 素のログで PII を確認する

```bash
./scripts/dd-search-logs.sh recent 60
```

```text
2026-12-15T08:00:40.031Z  [INFO]  azure  VaultGet (Success)  on kv-ddlogs-x3jjnu  from 203.0.113.10
```

行末の `from` が `callerIpAddress` です。**実在の IP アドレス**が入っています。
この値をメモしておきます (後で比較します)。

### PII ルールを設定する

1. Datadog UI → **Integrations** → **Microsoft Azure** → **Configuration**
1. **[Configure Log Forwarding]**
1. **既存のデプロイを更新**する方を選ぶ
1. **Log Filtering** → **Logs PII filtering** に次を入力する

```yaml
redact_ip_address:
  pattern: '[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}'
  replacement: 'x.x.x.x'
```

> [!WARNING]
> **画面に出ている公式の例をそのまま使わないでください。**
>
> 入力欄のプレースホルダには、ドットをエスケープしない例が出ています。
>
> ```text
> pattern: '[0-9]{1,3}.[0-9]{1,3}.[0-9]{1,3}.[0-9]{1,3}'
> ```
>
> 正規表現の `.` は**任意の 1 文字**です。これだと
> `192x168y0z1` や `1234567890123` のような IP ではない文字列まで
> 伏せ字になります。上のようにドットを `\.` でエスケープしてください。
>
> **公式の例が常に正しいとは限りません。** 正規表現は自分で検証してください。

### ⚠ 設定がフォワーダーに届くまで待つ

**保存した直後にログを出しても、マスクされません。**

Datadog UI の設定は、コントロールプレーンの `deployer-task` が
フォワーダーのジョブ定義を更新して初めて効きます。
このタスクは**30 分周期**なので、最大 30 分かかります。

反映されたかは、ジョブの環境変数で確認できます。

```bash
RG=datadog-log-forwarding
JOB=$(az containerapp job list -g "$RG" \
  --query "[?starts_with(name,'dd-log-forwarder')].name | [0]" -o tsv)

# PII_SCRUBBER_RULES が出てくれば反映済み
az containerapp job show -g "$RG" -n "$JOB" \
  --query 'properties.template.containers[0].env[].name' -o tsv

# いつ更新されたか
az containerapp job show -g "$RG" -n "$JOB" \
  --query 'systemData.lastModifiedAt' -o tsv
```

```text
AzureWebJobsStorage
DD_API_KEY
DD_SITE
CONTROL_PLANE_ID
CONFIG_ID
PII_SCRUBBER_RULES      ← これが増えていれば反映済み
DD_TELEMETRY
SPLIT_VNET_FLOW_TUPLES
SPLIT_NSG_FLOW_TUPLES
```

設定した内容そのものも確認できます。

```bash
az containerapp job show -g "$RG" -n "$JOB" \
  --query "properties.template.containers[0].env[?name=='PII_SCRUBBER_RULES'].value | [0]" -o tsv
```

```json
{"redact_ip_address": {"pattern": "[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}", "replacement": "x.x.x.x"}}
```

### 新しいログで確認する

**`lastModifiedAt` より後に発生したログ**でなければ意味がありません。

```bash
./scripts/gen-keyvault-audit.sh 3
# 2〜5 分待つ
./scripts/dd-search-logs.sh recent 15
```

```text
2026-12-15T08:12:53.428Z  [INFO]  azure  KeyList (Success)  on kv-ddlogs-x3jjnu  from x.x.x.x
2026-12-15T08:05:43.676Z  [INFO]  azure  VaultGet (Success)  on kv-ddlogs-x3jjnu  from x.x.x.x
```

**行末の `from` が `x.x.x.x` になっていれば成功です。**

> [!NOTE]
> 属性の中身をもっと詳しく見たいときは `detail` を使います。
>
> ```bash
> ./scripts/dd-search-logs.sh detail                             # 最新 1 件の全属性
> ./scripts/dd-search-logs.sh detail | jq '.attributes | keys'   # パス一覧
> ```

### マスクされないとき

> [!NOTE]
> **まず時刻を比べてください。**
>
> | 確認 | コマンド |
> | --- | --- |
> | 設定が届いた時刻 | `az containerapp job show ... --query systemData.lastModifiedAt` |
> | ログの発生時刻 | 検索結果の `timestamp` |
>
> **ログの方が古ければ、それが原因です。** 正規表現を疑う前にここを見ます。
> 筆者もこれで一度つまずきました。

### 古いログは変わらない

**設定前に届いたログを開いてください。IP アドレスは元のままです。**

| ログ | `callerIpAddress` |
| --- | --- |
| 設定前に届いたもの | 実在の IP |
| 設定後に届いたもの | `x.x.x.x` |

これがこの手順のいちばん大事な点です。

> [!IMPORTANT]
> **PII フィルタも遡及しません。**
>
> Lab 3 で学ぶパイプラインと同じ性質ですが、影響が違います。
> パイプラインの設定ミスは「検索しにくいログが残る」で済みます。
> PII の設定漏れは「**消せない個人情報が Datadog に残る**」です。
>
> 本番にログを流す前に設定してください。
> 流した後で気付いた場合、残っているログを消すには
> インデックスごと削除するしかありません。

### RE2 の制約

正規表現は **RE2** 形式で、PCRE とは書けることが違います。

| 機能 | PCRE | RE2 |
| --- | --- | --- |
| 後方参照 `\1` | ✅ | ❌ |
| 先読み `(?=...)` | ✅ | ❌ |
| 後読み `(?<=...)` | ✅ | ❌ |
| 文字クラス・量指定子 | ✅ | ✅ |

既存の正規表現資産をそのまま持ち込めないことがあります。
RE2 は「最悪ケースでも線形時間で終わる」ことを保証する代わりに
これらを削っています。壊れた正規表現でフォワーダーが
暴走しない、という設計です。

> [!NOTE]
> **要検証**: 正規表現がログ全体のテキストに適用されるのか、
> 特定のフィールドだけに適用されるのかは公式に記載がありません。
> 広めに当たる前提で、必要な情報まで潰していないか
> 設定後に必ず確認してください。

### Automated 限定の機能であること

> [!WARNING]
> **PII フィルタリングは Automated Log Forwarding 限定の機能です。**
>
> 手順 9 で扱う**手動構成では使えません**。テンプレートに該当する
> パラメータがありません。
>
> つまり「ネットワークを閉じる (手動構成)」と
> 「PII を送信前に消す (Automated)」は**両立しません**。
> どちらの要件が重いかで経路を選ぶことになります。

---

## 手順 9. 比較: 自分で診断設定を書くとどうなるか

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

> [!WARNING]
> **両方が同じリソースを触る状態は避けてください。**
>
> 名前を揃えるともっと悪いことが起きます。
> Datadog が付けた診断設定と同じ名前で Terraform が設定を作ると、
> **既存の設定を上書きして Datadog へのログ転送を自分で壊します**。
> `lab2-manual-diag.tf.disabled` のコメントに注意書きを入れてあります。

### 本当の選択肢は 2 つある

ここまで「Automated Log Forwarding」だけを扱ってきましたが、
Datadog には**手動構成 (Manual Log Forwarding)** というもう 1 つの経路があります。
テンプレートが別物で、トレードオフが綺麗に反転します。

| 観点 | Automated | **手動構成** |
| --- | --- | --- |
| デプロイスコープ | 管理グループ | **リソースグループ** |
| 管理グループの権限 | **必須** | **不要** |
| コントロールプレーン | あり (4 ジョブ) | **なし。あなたがその役割を担う** |
| 診断設定を付けるのは | Datadog (自動 discover) | **自分** |
| リソース追加への追従 | ✅ 自動 | ❌ 書き忘れると収集漏れ |
| 構成がコードに残る | ❌ | ✅ |
| **タグフィルタ** | ✅ | ❌ (不要。対象を自分で選ぶため) |
| **PII フィルタリング** | ✅ | ❌ |
| **VNet 統合 / プライベートエンドポイント** | ❌ | ✅ |
| スケーリング | ログ量に応じて自動 | 固定 (2 CPU / 4 GiB) |
| 既存 Storage / Container Apps 環境の流用 | ❌ | ❌ |

手動構成に「コントロールプレーンが無い」とは、**その仕事があなたに移る**という意味です。

| コントロールプレーンの仕事 | Automated | 手動構成 |
| --- | --- | --- |
| 対象のリソースを探す | `resources-task` | **あなたが決める** |
| 診断設定を付ける | `diag-settings-task` | **あなたが Terraform で書く** |
| フォワーダーを配備する | `deployer-task` | **あなたが ARM を実行する** |
| フォワーダーをスケールする | `scaling-task` | 固定。スケールしない |

手動構成のフォワーダーの環境変数 `CONTROL_PLANE_ID` が
`"none"` になっているのは、管理してくれる相手がいないからです。

> [!IMPORTANT]
> **管理グループが必要なのは「ロールを自動付与するため」です。**
>
> Automated は選んだサブスクリプションのマネージド ID にロールを配ります
> (手順 4 で見た表)。その付与操作に管理グループのスコープが要ります。
>
> 手動構成はロールを配らないので不要です。Bicep の README にも
> "`forwarder.bicep` deploys only the Container App job and storage account
> — no management group scope required" とあります。

### 手動構成ならネットワークを閉じられる

手順 4 で見たとおり、Automated が作る Storage は
`publicNetworkAccess: Enabled` / ネットワーク制限なしでした。
**手動構成のテンプレートにはこれを閉じるパラメータがあります。**

```text
enableVnetIntegration
  "Enable Virtual Network integration: deploys the Container App Environment
   into a virtual network and disables public access on the storage account
   (using a private endpoint instead)."
```

`true` にすると、VNet・委任サブネット・**Storage のプライベートエンドポイント**・
Private DNS ゾーンまで自動で構成され、**パブリックアクセスが無効化**されます。

Azure ポータルから開くと、**Networking** が独立したタブになっています。

```text
Deploy Datadog Log Forwarder
  Basics / Forwarder / Networking / 確認と作成
                      ^^^^^^^^^^
```

**管理グループを選ぶ欄がありません。** Automated では Basics で必須だった項目です。
ここがスコープの違いとして目に見える形で現れます。

Networking タブで `Deploy to your own virtual network` にチェックを入れると、
次の 3 つを指定します。新規作成と既存の選択の両方ができます。

| 項目 | 既定で作られるもの | サイズ |
| --- | --- | --- |
| Virtual Network | `datadog-log-forwarder-vnet` | ― |
| Container App Environment Subnet | `aca-subnet` (172.16.0.0/23) | **512 アドレス** |
| Private Endpoint Subnet | `pe-subnet` (172.16.2.0/28) | 16 アドレス |

> [!NOTE]
> **Container Apps のサブネットは /23 以上が必須です。**
> 既定が 512 アドレス (/23) なのはこの制約に合わせたものです。
> 既存サブネットを使う場合も /23 以上で、
> `Microsoft.App/environments` への委任が必要です。

既存ネットワークに繋ぐ場合のパラメータです。

| パラメータ | 用途 |
| --- | --- |
| `existingVnetId` | 既存 VNet を使う |
| `existingInfrastructureSubnetId` | 既存サブネット (**/23 以上**、`Microsoft.App/environments` への委任が必要) |
| `existingStoragePrivateEndpointSubnetId` | プライベートエンドポイント用サブネット |
| `existingPrivateDnsZoneId` | 既存の Private DNS ゾーン |

> [!NOTE]
> **Container Apps Environment の VNet 統合は作成時にしか設定できません。**
> Bicep の README に "Azure does not support adding a virtual network to an
> existing Container App Environment after deployment" とあります。
> 後から閉じることはできないので、**最初の選択が効きます**。

テンプレートは公開されています。

```bash
# DataDog/integrations-management を clone して
az deployment group create \
  --resource-group <RESOURCE_GROUP> \
  --template-file azure/logging_install/bicep/forwarder.bicep \
  --parameters datadogApiKey=<DD_API_KEY> enableVnetIntegration=true
```

### 手動構成で実際に作られるもの

実際にデプロイすると、リソースグループに **8 件**できます
(`enableVnetIntegration = true` の場合)。

| リソース | 名前の例 | 役割 |
| --- | --- | --- |
| Container Apps Environment | `datadog-log-forwarder-env` | ジョブの実行環境。**VNet 統合済み** |
| Container Apps job | `datadog-log-forwarder` | ログを送る本体。**これ 1 つだけ** |
| Storage Account | `ddlog**************` | ログの中継地点 |
| **Private Endpoint** | `ddlog*-blob-pe` | Storage の blob への閉域接続 |
| ネットワークインターフェイス | `ddlog*-blob-pe.nic.*` | 上記 PE のもの |
| Virtual Network | `datadog-log-forwarder-vnet` | 172.16.0.0/16 |
| Private DNS ゾーン | `privatelink.blob.core.windows.net` | PE の名前解決 |
| DNS ゾーンの VNet リンク | `blob-dns-zone-vnet-link` | 上記ゾーンと VNet の紐付け |

サブネットは 2 つです。

| サブネット | CIDR | 委任 |
| --- | --- | --- |
| `aca-subnet` | 172.16.0.0/23 | **`Microsoft.App/environments`** |
| `pe-subnet` | 172.16.2.0/28 | なし |

#### Automated との構成差

| | Automated | 手動構成 |
| --- | --- | --- |
| リソース数 | **10** | **8** |
| Container Apps job | **5** (4 タスク + フォワーダー) | **1** (フォワーダーのみ) |
| Storage Account | 2 (`ddlogstorage*` / `lfostorage*`) | **1** |
| Log Analytics | あり (フォワーダーのログ用) | **なし** |
| マネージド ID | あり (各タスクに SystemAssigned) | **なし** |
| VNet / PE / Private DNS | なし | **あり** |

コントロールプレーンが無いぶん、構成は素直です。
ジョブは `* * * * *` (1 分ごと) / 2 CPU / 4 GiB の固定で、Identity は `None` です。
Automated のフォワーダーと同じ形で、**Azure の権限を持たない**のも同じです。

#### セキュリティ設定の実測比較

**ここが手動構成を選ぶ理由です。**

| 設定 | Automated | **手動構成 (VNet 統合あり)** |
| --- | --- | --- |
| `publicNetworkAccess` | Enabled | **Disabled** |
| `networkRuleSet.defaultAction` | Allow | **Deny** |
| プライベートエンドポイント | 0 | **1 (blob)** |
| Container Apps の VNet 統合 | なし | **あり (`aca-subnet`)** |
| `allowBlobPublicAccess` | false | false |
| `minimumTlsVersion` | TLS1_2 | TLS1_2 |

Storage はインターネットから到達できなくなり、
フォワーダーは VNet 内のプライベートエンドポイント経由で読みます。

> [!NOTE]
> **Container Apps Environment の `internal` は `false` のままです。**
> これは「環境の受信用ロードバランサを内部専用にするか」の設定で、
> フォワーダーは受信しない (送信のみ) ため既定のままで問題ありません。
> 閉じているのは **Storage へのアクセス経路**です。
>
> フォワーダーは Datadog へ送信するため、**外向きの通信は必要**です。
> 完全な閉域にはなりません。

### Azure と Datadog を併用する

既存のログ基盤があり、**一部だけ Datadog に送りたい**場合の整理です。

> [!IMPORTANT]
> **1 つの診断設定に複数の宛先を書けます。**
>
> 宛先はラジオボタンではなくチェックボックスです。
> Terraform でも 4 つの宛先属性がすべて optional で、併記できます。
>
> ```text
> log_analytics_workspace_id   既存の LAW
> storage_account_id           Datadog フォワーダーの Storage
> eventhub_name                ―
> partner_solution_id          ―
> ```

#### パターン A: 既存の診断設定に宛先を 1 行足す

```hcl
resource "azurerm_monitor_diagnostic_setting" "kv" {
  name               = "to-law-and-datadog"
  target_resource_id = azurerm_key_vault.example.id

  # 既存の宛先はそのまま残す
  log_analytics_workspace_id = azurerm_log_analytics_workspace.existing.id

  # Datadog フォワーダーの Storage を足す
  storage_account_id = "<フォワーダーの Storage>"

  enabled_log { category = "AuditEvent" }
}
```

診断設定は 1 件のままなので、**5 件制限を消費しません**。
同じログを両方で見たい場合はこれが最も素直です。

#### パターン B: カテゴリで振り分ける

```hcl
# 監査ログだけ Datadog へ
resource "azurerm_monitor_diagnostic_setting" "to_datadog" {
  name               = "audit-to-datadog"
  target_resource_id = azurerm_key_vault.example.id
  storage_account_id = "<フォワーダーの Storage>"
  enabled_log { category = "AuditEvent" }
}

# それ以外は既存の LAW へ
resource "azurerm_monitor_diagnostic_setting" "to_law" {
  name                       = "all-to-law"
  target_resource_id         = azurerm_key_vault.example.id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.existing.id
  enabled_log { category_group = "allLogs" }
}
```

**重複を避けたいならこちら。** 設定は 2 件になりますが、同じログを二重に出しません。

#### パターン C: リソース単位で振り分ける

Datadog に送りたいリソースにだけ、Storage 宛の設定を足します。
Automated ならタグを付けるだけで同じことができます。

#### 選び方

| 要件 | パターン | 経路 |
| --- | --- | --- |
| 同じログを両方で見たい | **A** (宛先併記) | どちらでも |
| 重複課金を避けたい | **B** (カテゴリ分割) | どちらでも |
| 対象リソースを限定したい | **C** | どちらでも |
| リソースが頻繁に増える | タグフィルタ | **Automated** |
| ネットワークを閉じたい | ― | **手動構成** |

> [!IMPORTANT]
> **Automated は既存の診断設定を書き換えません。**
>
> 自分の名前 (`datadog_log_forwarding_*`) で**新規に追加**します。
> 既存の LAW 向け設定はそのまま残り、Datadog 用が 1 件増えるだけです。
> 既存基盤がある状態で Automated を使っても、壊れるのではなく**並走**します。
>
> 代償は 2 つです。
>
> - 診断設定が 1 件増える (5 件制限に近づく)
> - 同じログを 2 箇所にエクスポートする分の Azure 側コスト
>
> **「一部だけ Datadog に送る」だけが目的なら、Automated + タグフィルタが
> いちばん手間が少ない**です。対象にタグを 1 つ付けるだけで、
> 既存の診断設定には一切触れません。

### どちらを選ぶか

```text
ネットワークを閉じる要件がある     → 手動構成
管理グループの権限がない           → 手動構成
リソースが頻繁に増減する           → Automated
PII のマスキングが要る             → Automated
対象を少数に限定できる             → どちらでも
```

**手動構成ではタグフィルタが要りません。** 診断設定を自分で書くので、
対象は Terraform のコードそのものだからです。
いま見ている `lab2-manual-diag.tf` が、そのまま手動構成の世界です。

> [!WARNING]
> **Automated を動かしたまま手動構成をデプロイしないでください。**
>
> フォワーダーが 2 つ並び、Storage も 2 つになります。
> 手動構成のフォワーダーは**自分の Storage しか読まない**ので、
> 診断設定を向け直さない限りログは流れません。
>
> 試す場合は、先に Automated をアンインストールしてください
> ([第 8 章 ステップ①](08-cleanup.md))。
>
> **要検証**: 手動構成ページに Prerequisites の節は無く、
> 「サブスクリプション権限だけで完結する」とは明記されていません。
> 上記はテンプレートの中身 (リソースグループスコープ、`roleAssignments` を含まない)
> と、ポータルのタブに管理グループの選択が無いことからの判断です。

元に戻します。

```bash
mv lab2-manual-diag.tf lab2-manual-diag.tf.disabled
# apply していた場合は先に destroy する
```

---

## 手順 10. 振り返り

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
> **診断設定が付いたまま忘れる習慣をつけないこと**が実務では重要です。

---

## Lab 2 の確認クイズ

1. 診断設定を付けたのは誰ですか？ 自分の Terraform には書いていないのに、どうして付いたのですか？
1. タグフィルタを設定しないと何が起きますか？
1. フォワーダーの Storage Account (`ddlogstorage*`) と、ログの最終的な保管先はどう違いますか？
1. 診断設定を付けてから 30 分ログが来ません。異常ですか？
1. Terraform で同じ Key Vault に 2 つ目の診断設定を書いたら、Datadog 側のログは 2 倍になりますか？
1. PII フィルタを設定する前に届いたログの IP アドレスは、設定後に伏せ字になりますか？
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
1. **なりません。** PII フィルタはフォワーダーが送信する時点で適用されるので、
   すでに Datadog に届いたログには遡及しません。消すにはインデックスごと
   削除するしかありません。本番にログを流す**前に**設定してください。

</details>

---

前 ← [Lab 1: HTTP Logs Intake でログを 1 本送る](03-lab1-http-intake.md) ／
次 → [Lab 3: パイプラインでログを使える形にする](05-lab3-pipeline.md)
