# 第 8 章 後片付け

> ゴール: 課金と設定を完全に元に戻す。消し忘れがちなものを知る。
>
> 所要時間: 10 分

---

## 8-0. 片付ける順番

**順番が大事です。**

```text
① Datadog のモニターとダッシュボードを消す
       ↓
② Datadog の Azure インテグレーション登録を消す
       ↓
③ Azure リソースを消す (terraform destroy)
       ↓
④ 消え残りを確認する
```

**②と③を逆にすると**、Datadog が消えたリソースを読もうとして
`errors` が溜まり、`azure.*.count` のモニターが鳴り続けます。
必ず「Datadog を外す → Azure を消す」の順で行ってください。

---

## 8-1. ステップ①: モニターとダッシュボードを消す

### GUI で消す

1. **Monitors** → **Manage Monitors** → `env:study` や `managed_by:curl` タグで絞る
1. 対象を選んで **Delete**
1. **Dashboards** → `Azure Study - Key Vault` → 右上の歯車 → **Delete Dashboard**

> 既製の Azure ダッシュボード (`Azure Overview` など) は消せません。消す必要もありません。

### CLI で消す

```bash
cd "$(git rev-parse --show-toplevel)/datadog/metrics"
source scripts/00-env.sh

# この教材で作ったモニターを探す
curl -sS "https://api.${DD_SITE}/api/v1/monitor?monitor_tags=managed_by:curl" \
  -H "DD-API-KEY: ${DD_API_KEY}" -H "DD-APPLICATION-KEY: ${DD_APP_KEY}" \
  | jq '.[] | {id, name}'

# ID を指定して消す (ID は上の出力から)
curl -sS -X DELETE "https://api.${DD_SITE}/api/v1/monitor/<MONITOR_ID>" \
  -H "DD-API-KEY: ${DD_API_KEY}" -H "DD-APPLICATION-KEY: ${DD_APP_KEY}" | jq .
```

---

## 8-2. ステップ②: Datadog の Azure インテグレーション登録を消す

### CLI で削除する

```bash
./scripts/dd-azure-delete.sh
```

### GUI で削除する

**Integrations** → **Microsoft Azure** → **Configuration** →
対象のアプリ登録の行の ゴミ箱アイコン / `Delete`

確認:

```bash
./scripts/dd-azure-list.sh
# → [] になっていれば OK
```

---

## 8-3. ステップ③: Azure リソースを消す

```bash
cd terraform
terraform destroy
# → yes を入力
```

消えるもの (Lab 2 まで進んだ場合は 11 個):

```text
- azurerm_linux_web_app.study
- azurerm_service_plan.study
- azurerm_storage_account.study
- azurerm_role_assignment.me_key_vault_reader
- azurerm_key_vault.study
- azurerm_role_assignment.datadog_monitoring_reader
- azuread_application_federated_identity_credential.datadog
- azuread_service_principal.datadog
- azuread_application.datadog
- azurerm_resource_group.study
- random_string.suffix
```

> **Key Vault の論理削除について**
>
> Key Vault は削除しても既定では「論理削除 (soft delete)」状態で残り、
> 同じ名前を作り直せません。
> この教材の `providers.tf` では
> `purge_soft_delete_on_destroy = true` を設定しているので、
> `terraform destroy` で完全削除 (purge) されます。
>
> **これは学習用の設定です。** 本番環境では誤削除からの復旧ができなくなるので
> 設定しないでください。

---

## 8-4. ステップ④: 消え残りを確認する

### Azure リソース

```bash
# リソースグループが消えているか
az group exists --name "rg-ddstudy-datadog"
# → false なら OK
```

### 論理削除された Key Vault

```bash
az keyvault list-deleted --query '[].{name:name, scheduledPurgeDate:properties.scheduledPurgeDate}' -o table
```

残っていたら手動でパージします。

```bash
az keyvault purge --name "<Vault 名>" --location japaneast
```

### Entra ID のアプリ登録 (消し忘れの定番)

**ここが一番消え残りやすい場所です。**
アプリ登録は Entra ID (テナント) のオブジェクトで、
リソースグループの外にあるので、ポータルで気づきにくいのです。

```bash
# 残っていないか確認
az ad app list --display-name "datadog-azure-integration-study" \
  --query '[].{displayName:displayName, appId:appId}' -o table
```

残っていたら手動で削除します。

```bash
az ad app delete --id "<appId>"
```

さらに、削除済みアプリは 30 日間ゴミ箱に残ります。
完全に消したい場合:

```bash
az rest --method GET \
  --url 'https://graph.microsoft.com/v1.0/directory/deletedItems/microsoft.graph.application' \
  --query 'value[].{displayName:displayName, id:id}' -o table

# 完全削除
az rest --method DELETE \
  --url 'https://graph.microsoft.com/v1.0/directory/deletedItems/<オブジェクト ID>'
```

### ロール割り当ての孤児

アプリ登録を消すとロール割り当ては孤児 (Identity not found) になります。
通常は無害ですが、気になるなら確認して消します。

```bash
az role assignment list --all \
  --query "[?principalName==null].{role:roleDefinitionName, id:id}" -o table
```

---

## 8-5. 残しておいて良いもの

| もの | 課金 | 残してよいか |
| --- | --- | --- |
| Datadog の API キー / アプリケーションキー | なし | 残して OK。使い回せる。ただし不要なら消すほうが安全 |
| Datadog アカウント | トライアル期間内はなし | 残して OK |
| `terraform/.terraform.lock.hcl` | — | Git にコミットすべきファイル。残す |
| `terraform/terraform.tfvars` | — | ローカルのみ。Git 管理外。残して OK |
| `scripts/00-env.sh` | — | **API キーが入っているので、不要なら消す** |

---

## 8-6. 最終チェックリスト

- [ ] Datadog のモニターを消した
- [ ] Datadog のダッシュボードを消した
- [ ] `./scripts/dd-azure-list.sh` が `[]` を返す
- [ ] `az group exists --name rg-ddstudy-datadog` が `false`
- [ ] `az keyvault list-deleted` に残っていない
- [ ] `az ad app list --display-name "datadog-azure-integration-study"` が空
- [ ] (任意) `scripts/00-env.sh` を消した / Datadog のキーを無効化した

---

## おつかれさまでした

この教材で身についたこと:

```text
✅ Datadog が Azure のメトリクスをどう取っているか (エージェントレス / Azure Monitor API)
✅ OIDC ワークロード ID フェデレーションで、パスワードなしに接続する方法
✅ Terraform で Azure リソースと Entra ID の身分証を作る方法
✅ Datadog を GUI と CLI (API) の両方で設定する方法
✅ メトリクス名前空間とタグの規則
✅ 収集範囲とコストを制御する 4 つのレバー
✅ クラウドメトリクス特有のアラート設計の罠
✅ 詰まったときの切り分け手順
```

次に学ぶとよいもの:

| トピック | 入口 |
| --- | --- |
| ログ収集 | Datadog の Azure Automated Log Forwarding (Event Hub / Storage 経由) |
| APM / トレース | App Service への `serverless-init` 導入 |
| Azure Native Integration | Azure Marketplace の Datadog リソース ([第 2 章 2-5](02-secretless-auth.md)) |
| Cloud Security | `cspm_enabled` (要 `resource_collection_enabled: true`) |
| Terraform での Datadog 管理 | `datadog_integration_azure` / `datadog_monitor` / `datadog_dashboard` リソース |

---

前 ← [第 7 章 トラブルシューティング](07-troubleshooting.md) ／
参考 → [第 9 章 リファレンス](99-reference.md)
