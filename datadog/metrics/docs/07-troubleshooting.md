# 第 7 章 トラブルシューティング

> メトリクスが出ないとき、何をどの順番で調べるか。
> **闇雲に設定をいじらないこと**が一番大事です。壊れていないものを壊してしまいます。

---

## 7-0. まず 10 分待つ

| 待つべき時間 | 理由 |
| --- | --- |
| 設定直後 | **最大 10 分** かかります |
| 新しいリソースを作った後 | **2〜10 分** (次のポーリングを待つ) |
| 容量系メトリクス (`used_capacity` など) | **最大 1 時間** (Azure Monitor 側の粒度) |

**「設定したのにグラフが出ない」の 7 割はこれです。**
10 分経っていないなら、何もせずに待ってください。

---

## 7-1. 切り分けの順番

経路は 4 段あります。**上流から順に確認します。**

```text
① Azure リソースがメトリクスを出しているか
       ↓
② Datadog 用アプリ登録に権限があるか
       ↓
③ Datadog が認証できているか
       ↓
④ Datadog が収集する設定になっているか
```

---

## 7-2. ステップ①: Azure 側にメトリクスが存在するか

**Datadog を疑う前に、Azure にそもそも値があるかを確認します。**
ここで値がなければ、Datadog は何も悪くありません。

```bash
cd "$(git rev-parse --show-toplevel)/datadog/metrics"

KV_ID=$(terraform -chdir=terraform output -raw key_vault_id)

# Key Vault の API ヒット数を Azure 側で直接見る
az monitor metrics list \
  --resource "$KV_ID" \
  --metric ServiceApiHit \
  --aggregation Total \
  --interval PT1M \
  --start-time "$(date -u -v-1H '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || date -u -d '1 hour ago' '+%Y-%m-%dT%H:%M:%SZ')" \
  --query 'value[].timeseries[].data[?total != null]' -o table
```

| 結果 | 判断 |
| --- | --- |
| 値が出る | Azure 側は正常。ステップ②へ |
| 空 | **Azure 側にそもそも値がない**。`./scripts/gen-keyvault-traffic.sh` で API を叩いてから再確認 |

利用可能なメトリクス名を調べたいときは:

```bash
az monitor metrics list-definitions --resource "$KV_ID" \
  --query '[].{name:name.value, unit:unit, interval:metricAvailabilities[0].timeGrain}' -o table
```

---

## 7-3. ステップ②: アプリ登録に権限があるか

```bash
CLIENT_ID=$(terraform -chdir=terraform output -raw datadog_client_id)
SUB_ID=$(terraform -chdir=terraform output -raw subscription_id)

az role assignment list --assignee "$CLIENT_ID" --subscription "$SUB_ID" \
  --query '[].{role:roleDefinitionName, scope:scope}' -o table
```

**`Monitoring Reader` が出てこなければここが原因です。**

| 症状 | 対処 |
| --- | --- |
| 何も表示されない | `terraform apply` を再実行。ロール割り当てが失敗していた可能性 |
| `Reader` だけある | `Monitoring Reader` が必要。Datadog の要件は `Monitoring Reader` |
| スコープがリソースグループになっている | そのリソースグループ外のリソースは収集されない。意図した設定か確認 |

---

## 7-4. ステップ③: Datadog が認証できているか

**ここが一番よくある failure point です。**

```bash
source scripts/00-env.sh
./scripts/dd-azure-list.sh | jq '.[] | {client_id, secretless_auth_enabled, errors}'
```

### `errors` が空ではない場合

| errors の内容 (例) | 原因 | 対処 |
| --- | --- | --- |
| `AADSTS70021` / `No matching federated identity record found` | **issuer / subject の不一致** | 下の 7-4-1 を参照 |
| `AADSTS7000215` / `Invalid client secret` | `secretless_auth_enabled` が false なのにシークレットがない | `secretless_auth_enabled: true` で PUT し直す |
| `AADSTS700016` / `Application not found` | `client_id` が間違っている、またはアプリ登録が削除された | `terraform output datadog_client_id` と見比べる |
| `AuthorizationFailed` / `does not have authorization` | ロール割り当てがない | ステップ② に戻る |
| `Tenant not found` | `tenant_name` が間違っている | `terraform output datadog_tenant_name` と見比べる |

### 7-4-1. issuer / subject の不一致を直す

これが Secretless Auth で一番多いトラブルです。

```bash
# Azure 側に登録されている値を確認
az ad app federated-credential list --id "$CLIENT_ID" \
  --query '[].{name:name, issuer:issuer, subject:subject, audiences:audiences}' -o yaml
```

出てきた値と、**Datadog UI の表示**を 1 文字ずつ見比べます。

チェックポイント:

- [ ] `issuer` の末尾に余計な `/` が付いていないか
- [ ] 前後に空白が混ざっていないか (コピペ事故の定番)
- [ ] `subject` の大文字小文字が合っているか
- [ ] `audiences` が `api://AzureADTokenExchange` になっているか
- [ ] **Datadog のサイトを乗り換えていないか** (サイトごとに issuer が違う)
- [ ] **Datadog の組織を作り直していないか** (組織ごとに subject が違う)

直し方:

```bash
# 1. Datadog UI から正しい値を取り直す
#    Integrations → Microsoft Azure → Configuration → 対象を選択
#    → Set Up Secretless Auth

# 2. terraform.tfvars を修正

# 3. フェデレーション資格情報を作り直す
cd terraform
terraform apply
# → issuer/subject は変更時に再作成される

# 4. Datadog 側で検証する
#    GUI: Set Up Secretless Auth 画面の [Verify Credential] をクリック
```

### `errors` が空なのにメトリクスが出ない場合

認証は通っています。ステップ④へ。

---

## 7-5. ステップ④: 収集する設定になっているか

```bash
./scripts/dd-azure-list.sh | jq '.[] | {
  metrics_enabled,
  metrics_enabled_default,
  resource_provider_configs,
  app_service_plan_filters,
  host_filters
}'
```

| 症状 | 原因 |
| --- | --- |
| `metrics_enabled: false` | メトリクス収集そのものが無効 |
| `metrics_enabled_default: false` かつ `resource_provider_configs` が空 | **全プロバイダーの収集が止まっている** ([Lab 3](05-lab3-scope.md) の `narrow` を戻し忘れ) |
| `app_service_plan_filters` に一致しないタグが入っている | App Service / Function のメトリクスだけが止まる |
| `host_filters` に一致しないタグが入っている | VM のメトリクスだけが止まる |

全部元に戻すには:

```bash
./scripts/dd-azure-scope.sh reset
```

---

## 7-6. メトリクス名で見つからないとき

**設定ではなく「名前を間違えている」ケース**も多いです。

```bash
# 直近 1 時間にアクティブだった azure.* メトリクスの実物を見る
./scripts/dd-check-metrics.sh list
```

よくある間違い:

| 間違い | 正しい |
| --- | --- |
| `azure.web_sites.requests` | `azure.app_services.requests` |
| `azure.key_vault.service_api_hit` | `azure.keyvault_vaults.service_api_hit` |
| `azure.storage.blob_count` | `azure.storage_storageaccounts_blobservices.blob_count` |
| `azure.app_service_plan.cpu_percentage` | `azure.web_serverfarms.cpu_percentage` |

GUI では **Metrics → Summary** で `azure.` と検索すると、
実際に存在するメトリクスの一覧とタグが見られます。
推測で名前を書くより、ここで実物を確認するのが速いです。

---

## 7-6-2. `azure.*.count` だけが出ないとき

`azure.keyvault_vaults.count` のような `*.count` メトリクスは、
Azure Monitor が出しているものではありません。
**Datadog がリソース一覧 API と Resource Health プロバイダーから独自に作っている**
メトリクスです。

そのため、`Microsoft.ResourceHealth` リソースプロバイダーが
サブスクリプションに登録されていないと出ません。

```bash
az provider show --namespace Microsoft.ResourceHealth \
  --query '{namespace:namespace, state:registrationState}' -o table
```

`Registered` でなければ登録します (数分かかります)。

```bash
az provider register --namespace Microsoft.ResourceHealth
```

> 他のメトリクス (`service_api_hit` など) は出ているのに `count` だけ出ない、
> という症状のときにここを疑ってください。

---

## 7-7. Terraform 側のエラー

| エラー | 原因 | 対処 |
| --- | --- | --- |
| `Insufficient privileges to complete the operation` | アプリ登録を作る権限がない | [第 1 章 1-3 (B)](01-prerequisites.md)。自分のテナントで実行する |
| `AuthorizationFailed` (role assignment) | サブスクリプションの権限不足 | Owner または User Access Administrator が必要 |
| `PrincipalNotFound` | サービスプリンシパルの複製待ち | もう一度 `terraform apply` |
| `VaultAlreadyExists` / `is already in use` | Key Vault 名が世界で重複、または論理削除済みの同名 Vault が残っている | `terraform apply -replace=random_string.suffix` |
| `A resource with the ID ... already exists` | 手動で作ったものと衝突 | `terraform import` するか、手動で作ったものを消す |
| `resource provider ... is not registered` | リソースプロバイダー未登録 | `providers.tf` の `provider "azurerm"` に `resource_provider_registrations = "none"` を追記し、`az provider register --namespace Microsoft.KeyVault` を手動実行 |
| `subscription_id is required` | `terraform.tfvars` の `subscription_id` が未設定 | `az account show --query id -o tsv` の値を設定 |

---

## 7-8. Datadog API のエラー

| HTTP | レスポンス | 原因 |
| --- | --- | --- |
| 400 | `{"errors":["Azure Integration not yet installed. Please install before performing this action."]}` | **エラーではない場合が多い**。Azure インテグレーションが 1 つも登録されていないだけ。Lab 1 の手順 4 より前なら正常。ここまで到達している時点で認証は通っている |
| 400 | 上記以外の `{"errors":["..."]}` | リクエストボディのフィールド名や型の誤り |
| 403 | `{"errors":["Forbidden"]}` | API キー / アプリケーションキーが誤り、または `DD_SITE` が違う |
| 403 | `{"errors":["Authentication error"]}` | アプリケーションキーが未設定 (API キーだけでは設定系 API は使えない) |
| 403 | 権限エラー | Datadog 側のロールに `azure_configurations_manage` がない |
| 404 | — | パスの誤り、または `DD_SITE` が違う |
| 409 | `already exists` | 同じ `tenant_name` + `client_id` が既に登録済み。POST ではなく PUT を使う |

`DD_SITE` の確認:

```bash
echo "$DD_SITE"
# ブラウザの URL と一致しているか。https:// や app. を含めてはいけない
```

---

## 7-9. 「全部確認したのに出ない」ときの最終手段

順番に試してください。**上から順に、破壊的でない順に並んでいます。**

```bash
# 1. Datadog 側の設定を素の状態で PUT し直す
./scripts/dd-azure-scope.sh reset

# 2. Azure 側のフェデレーション資格情報を作り直す
cd terraform
terraform apply -replace=azuread_application_federated_identity_credential.datadog
cd ..

# 3. Datadog の GUI で Verify Credential を実行
#    Integrations → Microsoft Azure → Configuration → 対象 → Set Up Secretless Auth

# 4. Datadog 側の登録を削除して作り直す
./scripts/dd-azure-delete.sh
./scripts/dd-azure-create.sh

# 5. すべて作り直す (最後の手段)
./scripts/dd-azure-delete.sh
cd terraform && terraform destroy && terraform apply && cd ..
./scripts/dd-azure-create.sh
```

それでも解決しない場合は、
Datadog のサポート (アプリ内のチャットまたは <support@datadoghq.com>) に
次の情報を添えて問い合わせるのが早いです。

- Datadog のサイト (`DD_SITE`)
- アプリ登録の `client_id` (シークレットではないので共有して問題ありません)
- `./scripts/dd-azure-list.sh` の出力の `errors` の内容
- `az ad app federated-credential list` の出力

---

前 ← [Lab 4: ダッシュボードとモニター](06-lab4-dashboard-monitor.md) ／
次 → [第 8 章 後片付け](08-cleanup.md)
