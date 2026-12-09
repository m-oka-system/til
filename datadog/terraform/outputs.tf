########################################
# Datadog 側の設定に使う値
########################################

output "datadog_tenant_name" {
  description = "Datadog に入力する Tenant ID (API 上のフィールド名は tenant_name)"
  value       = data.azurerm_client_config.current.tenant_id
}

output "datadog_client_id" {
  description = "Datadog に入力する Client ID (= アプリ登録のアプリケーション ID)"
  value       = azuread_application.datadog.client_id
}

output "datadog_app_object_id" {
  description = "アプリ登録のオブジェクト ID (Azure Portal で探すとき用)"
  value       = azuread_application.datadog.object_id
}

output "datadog_service_principal_object_id" {
  description = "サービスプリンシパルのオブジェクト ID (ロール割り当ての確認用)"
  value       = azuread_service_principal.datadog.object_id
}

# そのまま `curl -d @-` に流せる JSON。scripts/dd-azure-create.sh が利用する
output "datadog_api_payload" {
  description = "Datadog API (POST /api/v1/integration/azure) にそのまま投げられるリクエストボディ"
  value = jsonencode({
    tenant_name                 = data.azurerm_client_config.current.tenant_id
    client_id                   = azuread_application.datadog.client_id
    secretless_auth_enabled     = true
    metrics_enabled             = true
    resource_collection_enabled = true
    custom_metrics_enabled      = false
    automute                    = false
  })
}

########################################
# Lab で作った Azure リソース
########################################

output "subscription_id" {
  description = "監視対象サブスクリプション ID"
  value       = var.subscription_id
}

output "resource_group_name" {
  description = "Lab のリソースグループ名"
  value       = azurerm_resource_group.study.name
}

output "key_vault_name" {
  description = "Lab 1 で作った Key Vault の名前 (トラフィック生成スクリプトで使う)"
  value       = azurerm_key_vault.study.name
}

output "key_vault_id" {
  description = "Key Vault のリソース ID。Datadog のメトリクスタグ resource_id と一致する"
  value       = azurerm_key_vault.study.id
}

########################################
# 確認用サマリ
########################################

output "next_steps" {
  description = "apply 後にやること"
  value       = <<-EOT

    ✅ Azure 側の準備ができました。

      Tenant ID : ${data.azurerm_client_config.current.tenant_id}
      Client ID : ${azuread_application.datadog.client_id}
      Key Vault : ${azurerm_key_vault.study.name}

    次は Datadog にこのアプリ登録を登録します。

      CLI の場合: ./scripts/dd-azure-create.sh
      GUI の場合: docs/03-lab1-keyvault.md の「手順 4」を参照

  EOT
}
