# 第 9 章 リファレンス

---

## 9-1. メトリクス名前空間の対応表

Datadog のメトリクス名は
`azure.<リソースプロバイダーを小文字化したもの>.<メトリクス名のスネークケース>` という規則です。

### この教材で使うもの

| Azure のリソースの種類 | Datadog の名前空間 |
| --- | --- |
| `Microsoft.KeyVault/vaults` | `azure.keyvault_vaults` |
| `Microsoft.KeyVault/managedHSMs` | `azure.keyvault_managedhsms` |
| `Microsoft.Storage/storageAccounts` | `azure.storage_storageaccounts` |
| `Microsoft.Storage/storageAccounts/blobServices` | `azure.storage_storageaccounts_blobservices` |
| `Microsoft.Storage/storageAccounts/fileServices` | `azure.storage_storageaccounts_fileservices` |
| `Microsoft.Storage/storageAccounts/queueServices` | `azure.storage_storageaccounts_queueservices` |
| `Microsoft.Storage/storageAccounts/tableServices` | `azure.storage_storageaccounts_tableservices` |
| `Microsoft.Web/serverfarms` (App Service Plan) | `azure.web_serverfarms` |
| `Microsoft.Web/sites` (Web App / Function App) | **`azure.app_services`** ← 規則の例外 |

### 覚えておくと便利な例外

| リソース | 推測しそうな名前 | 実際の名前 |
| --- | --- | --- |
| Web App / Function App | `azure.web_sites` | **`azure.app_services`** |
| App Service Plan | `azure.app_serviceplan` | **`azure.web_serverfarms`** |

---

## 9-2. Key Vault の主なメトリクス

| Datadog のメトリクス | 型 | 意味 | 値が出る条件 |
| --- | --- | --- | --- |
| `azure.keyvault_vaults.count` | gauge | Key Vault の存在と正常性 (Datadog 独自) | 常に |
| `azure.keyvault_vaults.service_api_hit` | count | データプレーン API のコール数 | API を叩いたとき |
| `azure.keyvault_vaults.service_api_latency` | gauge | API のレイテンシ (ms) | API を叩いたとき |
| `azure.keyvault_vaults.service_api_result` | count | API の結果。`statuscode` タグで分けられる | API を叩いたとき |
| `azure.keyvault_vaults.availability` | gauge | 可用性 (%) | API を叩いたとき |
| `azure.keyvault_vaults.saturation_shoebox` | gauge | Vault の容量使用率 (%) | 常に |

---

## 9-3. Lab 2 で使う主なメトリクス

### App Service (`azure.app_services.*`)

| メトリクス | 意味 |
| --- | --- |
| `requests` | リクエスト総数 (ステータス問わず) |
| `http2xx` / `http4xx` / `http5xx` / `http403` | ステータス別の数 |
| `average_response_time` | 平均応答時間 |
| `memory_working_set` | 使用メモリ |
| `cpu_time` | CPU 消費時間 (秒)。Free/Shared ティアで使われる |
| `bytes_received` / `bytes_sent` | 送受信バイト数 |
| `requests_in_application_queue` | アプリケーションキューの待ち数 |

> `azure.app_services.enhanced.*` は別物です。
> App Service 内に `serverless-init` を入れたときに出る拡張メトリクスで、
> この教材では扱いません。

### App Service Plan (`azure.web_serverfarms.*`)

| メトリクス | 意味 |
| --- | --- |
| `cpu_percentage` | CPU 使用率 |
| `memory_percentage` | メモリ使用率 |
| `current_instance_count` | 現在のインスタンス数 |
| `number_of_sites` | プラン上のサイト数 |
| `http_queue_length` | HTTP リクエストキューの平均待ち数 |
| `bytes_received` / `bytes_sent` | 送受信バイト数 |
| `tcp_established` | 確立された TCP 接続数 |

### Storage (`azure.storage_storageaccounts*.*`)

| メトリクス | 意味 | 粒度 |
| --- | --- | --- |
| `used_capacity` | 使用容量 | **1 時間** |
| `transactions` | トランザクション数 | 1 分 |
| `availability` | 可用性 (%) | 1 分 |
| `ingress` / `egress` | 受信 / 送信バイト数 | 1 分 |
| `success_e2e_latency` | エンドツーエンドのレイテンシ | 1 分 |
| `success_server_latency` | サーバー側のレイテンシ | 1 分 |
| `blob_count` / `blob_capacity` (blobservices) | Blob の数 / 容量 | **1 時間** |

---

## 9-4. Datadog が自動で付けるタグ

| タグ | 例 |
| --- | --- |
| `subscription_id` | `e0708f92-...` |
| `subscription_name` | `My Subscription` |
| `resource_group` | `rg-ddstudy-datadog` |
| `region` | `japaneast` |
| `name` | `kv-ddstudy-a1b2c3` |
| `resource_id` | `/subscriptions/.../providers/Microsoft.KeyVault/vaults/kv-...` |
| `statuscode` (一部のメトリクス) | `200` / `403` |
| **Azure のカスタムタグ** | `env:study`、`managed_by:terraform` など、Azure 側で付けたタグがそのまま来る |

---

## 9-5. `datadog_integration_azure` / API のフィールド一覧

Terraform リソース `datadog_integration_azure` と
API `/api/v1/integration/azure` のフィールドは 1:1 対応しています。

| フィールド | 型 | 既定値 | 意味 |
| --- | --- | --- | --- |
| `tenant_name` | string | **必須** | Entra ID のテナント ID |
| `client_id` | string | **必須** | アプリ登録のアプリケーション ID |
| `client_secret` | string | — | クライアントシークレット。`secretless_auth_enabled = true` なら不要 |
| `secretless_auth_enabled` | bool | `false` | **true で OIDC フェデレーション認証になる** |
| `metrics_enabled` | bool | `true` | メトリクス収集の ON/OFF |
| `metrics_enabled_default` | bool | `true` | `resource_provider_configs` に書いていないプロバイダーを収集するか |
| `resource_provider_configs` | list | `[]` | `{ namespace, metrics_enabled }` の配列。`namespace` は `Microsoft.KeyVault` のような形 |
| `resource_collection_enabled` | bool | — | リソースの**構成情報**を集めるか。メトリクスとは別系統。`azure.*.count` と Resource Catalog に必要。**課金への影響なし** ([Lab 1 の解説](03-lab1-keyvault.md)) |
| `custom_metrics_enabled` | bool | `false` | Application Insights のカスタムメトリクスを取り込むか (**課金注意**。理由は [Lab 3](05-lab3-scope.md) を参照) |
| `usage_metrics_enabled` | bool | `true` | `azure.usage.*` メトリクスを集めるか |
| `automute` | bool | `false` | VM の計画停止中にモニターを止めるか |
| `host_filters` | string | `""` | VM をタグで絞る。書式は下記 |
| `app_service_plan_filters` | string | `""` | App Service Plan をタグで絞る。**プラン上のアプリ / Function も一緒に除外される。判定に使われるのはプラン側のタグだけで、アプリ / Function 自身のタグは無視される** |
| `container_app_filters` | string | `""` | Container Apps をタグで絞る |

### タグフィルタ 3 種の書式

`host_filters` / `app_service_plan_filters` / `container_app_filters` は
いずれも同じ書式の文字列です (Datadog の画面では「Show Filter Syntax」で確認できます)。

| 記法 | 意味 |
| --- | --- |
| `key:value` | 許可リスト。このタグを持つリソースを取り込む |
| `!key:value` | 除外。このタグを持つリソースを外す |
| `?` / `*` | 1 文字 / 複数文字のワイルドカード |

```text
許可タグどうし : OR   (どれか 1 つ当たれば対象)
除外タグどうし : OR   (どれか 1 つ当たれば除外)
許可 と 除外   : AND  (許可に当たり、かつ除外に当たらない)

例: datadog:monitored,!region:us-east-?
    → datadog:monitored を持ち、かつ region:us-east-? を持たないものだけ
```

> **カンマの意味がメトリクスクエリとは逆です。**
> 収集フィルタのカンマは **OR**、クエリのタグフィルタ (`{a,b}`) のカンマは **AND** です。
> 詳しくは [Lab 3 の 3-4](05-lab3-scope.md) を参照してください。
| `cspm_enabled` | bool | `false` | Cloud Security Management のスキャン。`resource_collection_enabled = true` が必要 |
| `errors` | list | (読み取り専用) | 設定上のエラー。**トラブルシュートで最初に見る場所** |

---

## 9-6. API エンドポイント

| 操作 | メソッド | パス |
| --- | --- | --- |
| 一覧 | GET | `/api/v1/integration/azure` |
| 作成 | POST | `/api/v1/integration/azure` |
| 更新 (**置き換え**) | PUT | `/api/v1/integration/azure` |
| 削除 | DELETE | `/api/v1/integration/azure` |
| ホストフィルタのみ更新 | POST | `/api/v1/integration/azure/host_filters` |
| メトリクス一覧 | GET | `/api/v1/metrics?from=<unix 秒>` |
| 時系列クエリ | GET | `/api/v1/query?from=&to=&query=` |
| モニター作成 | POST | `/api/v1/monitor` |

認証ヘッダー:

```text
DD-API-KEY: <API キー>
DD-APPLICATION-KEY: <アプリケーションキー>
```

ベース URL は `https://api.${DD_SITE}` です。

---

## 9-7. 用語集

| 用語 | 意味 |
| --- | --- |
| **Azure Monitor** | Azure 標準のメトリクス / ログの基盤。プラットフォームメトリクスは自動収集・無料・約 93 日保持 |
| **プラットフォームメトリクス** | リソースが自動で出すメトリクス。設定も課金も不要 |
| **リソースプロバイダー** | `Microsoft.KeyVault` のような、サービス種別の名前空間 |
| **アプリ登録 (App Registration)** | Entra ID 上の「アプリケーションの定義」。`client_id` の持ち主 |
| **サービスプリンシパル** | アプリ登録の「このテナントでの実体」。ロールはここに付く |
| **フェデレーション資格情報 (Federated Identity Credential)** | 「この issuer / subject のトークンを信じる」という信頼設定 |
| **ワークロード ID フェデレーション** | 外部 IdP のトークンと Entra ID のアクセストークンを交換する仕組み |
| **OIDC (OpenID Connect)** | 署名付き ID トークンをやり取りする認証プロトコル |
| **issuer** | トークンの発行者。OIDC の `iss` クレーム |
| **subject** | トークンが表すワークロード。OIDC の `sub` クレーム。Datadog では "External ID" とも呼ばれる |
| **audience** | トークンの宛先。Azure では `api://AzureADTokenExchange` 固定 |
| **Monitoring Reader** | Azure 組み込みロール。`*/read` を含む読み取り専用ロール |
| **自動発見 (auto-discovery)** | スコープ内の新しいリソースを自動的に収集対象にする挙動 |
| **`.as_count()`** | Datadog のクエリ修飾子。レート型で送られたメトリクスを「実数」で評価する。**Azure インテグレーションのメトリクスは `type: count` で登録済みなので不要** ([Lab 4 の罠 3](06-lab4-dashboard-monitor.md)) |
| **`notify_no_data`** | データが来ないときに通知するモニター設定。疎なメトリクスではオフにする |
| **`new_group_delay`** | 新しいグループ (リソース) の評価を遅らせる秒数。誤報防止 |

---

## 9-8. 公式ドキュメント

### Datadog

| 内容 | URL |
| --- | --- |
| Azure インテグレーション (概要・メトリクス一覧) | <https://docs.datadoghq.com/ja/integrations/azure/> |
| Getting Started with Azure (セットアップ手順) | <https://docs.datadoghq.com/getting_started/integrations/azure/> |
| Azure Advanced Configuration | <https://docs.datadoghq.com/integrations/guide/azure-advanced-configuration/> |
| Azure Integration Billing (課金の考え方) | <https://docs.datadoghq.com/account_management/billing/azure/> |
| Azure Native Integration | <https://docs.datadoghq.com/integrations/guide/azure-native-integration/> |
| Azure Key Vault インテグレーション | <https://docs.datadoghq.com/integrations/azure_key_vault/> |
| Azure App Services インテグレーション | <https://docs.datadoghq.com/integrations/azure-app-services/> |
| Azure App Service Plan インテグレーション | <https://docs.datadoghq.com/integrations/azure-appserviceplan/> |
| Azure インテグレーション API | <https://docs.datadoghq.com/api/latest/azure-integration/> |
| Secretless 認証の解説記事 | <https://www.datadoghq.com/blog/azure-secretless-authentication/> |

### Microsoft

| 内容 | URL |
| --- | --- |
| ワークロード ID フェデレーション | <https://learn.microsoft.com/ja-jp/entra/workload-id/workload-identity-federation> |
| Monitor カテゴリの組み込みロール | <https://learn.microsoft.com/ja-jp/azure/role-based-access-control/built-in-roles/monitor> |
| Azure Monitor でサポートされるメトリクス | <https://learn.microsoft.com/ja-jp/azure/azure-monitor/reference/supported-metrics/metrics-index> |
| Key Vault の価格 | <https://azure.microsoft.com/ja-jp/pricing/details/key-vault/> |
| App Service の価格 | <https://azure.microsoft.com/ja-jp/pricing/details/app-service/linux/> |

### Terraform

| 内容 | URL |
| --- | --- |
| `datadog_integration_azure` | <https://registry.terraform.io/providers/DataDog/datadog/latest/docs/resources/integration_azure> |
| `azuread_application_federated_identity_credential` | <https://registry.terraform.io/providers/hashicorp/azuread/latest/docs/resources/application_federated_identity_credential> |
| `azurerm_key_vault` | <https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/key_vault> |
| `azurerm_role_assignment` | <https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment> |

---

## 9-9. 付録: Datadog 側も Terraform で管理する場合

この教材は「Datadog は GUI / CLI」という分担でしたが、
Datadog も Terraform で管理できます。

```hcl
terraform {
  required_providers {
    datadog = {
      source  = "DataDog/datadog"
      version = "~> 4.32"
    }
  }
}

provider "datadog" {
  # 環境変数 DD_API_KEY / DD_APP_KEY / DD_HOST でも渡せる
  api_url = "https://api.datadoghq.com/"
}

resource "datadog_integration_azure" "study" {
  tenant_name = data.azurerm_client_config.current.tenant_id
  client_id   = azuread_application.datadog.client_id

  # シークレットレス認証
  secretless_auth_enabled = true

  metrics_enabled             = true
  metrics_enabled_default     = false
  resource_collection_enabled = true
  custom_metrics_enabled      = false
  automute                    = false

  resource_provider_configs {
    namespace       = "Microsoft.KeyVault"
    metrics_enabled = true
  }

  depends_on = [
    azuread_application_federated_identity_credential.datadog,
    azurerm_role_assignment.datadog_monitoring_reader,
  ]
}
```

| 長所 | 短所 |
| --- | --- |
| Azure と Datadog を 1 回の `apply` で揃えられる | Datadog の API キーを Terraform の実行環境に置く必要がある |
| 設定がコードとしてレビューできる | `issuer` / `subject` は結局 UI から取ってくる必要がある |
| 環境の複製が簡単 | state に Datadog の設定が入るので管理が必要 |

実務では**こちらが本命**です。
この教材で GUI / CLI を先にやったのは、
「API のどのフィールドが GUI のどの項目なのか」を
体で覚えてから Terraform に移るほうが、
あとでトラブルシュートができるようになるからです。

---

前 ← [第 8 章 後片付け](08-cleanup.md) ／
目次 → [README](../README.md)
