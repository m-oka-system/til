########################################
# Datadog 側の設定に使う値
########################################

# ⚠ Lab 2 手順 2 でこの文字列を Datadog UI にそのまま貼る。
#
# Automated Log Forwarding はサブスクリプション単位でしか対象を絞れないので、
# このタグフィルタが「関係ないリソースを巻き込まない」ための唯一の防壁になる。
#
# 書式: key:value のカンマ区切り。`*` `?` のワイルドカードが使え、
#       先頭に `!` を付けると除外になる (除外が優先される)。
output "datadog_log_forwarding_tag_filter" {
  description = "Datadog UI の Log Forwarding 設定に貼り付けるタグフィルタ文字列"
  value       = "${var.log_forward_tag_key}:${var.log_forward_tag_value}"
}

# そのまま `curl -d @-` に流せる JSON。scripts/dd-search-logs.sh が利用する。
#
# クエリをフリーテキスト検索 (Key Vault 名をそのまま投げる) にしているのは意図的。
# `@resourceId:...` のような属性指定はファセットが必要で、
# それを作るのは Lab 3 の仕事である。Lab 2 の段階では
# 「とにかく届いているか」を確かめたいので、属性に依存しない形にしておく。
#
# 補足: Azure の診断ログの resourceId は大文字で入ることがあるので、
# 属性で完全一致を狙うと空振りしやすい。これも Lab 3 で扱う。
output "datadog_logs_search_payload" {
  description = "Datadog API (POST /api/v2/logs/events/search) にそのまま投げられるリクエストボディ"
  value = jsonencode({
    filter = {
      query = azurerm_key_vault.study.name
      from  = "now-1h"
      to    = "now"
    }
    sort = "-timestamp"
    page = {
      limit = 25
    }
  })
}

########################################
# Lab で作った Azure リソース
########################################

output "subscription_id" {
  description = "ログ収集対象サブスクリプション ID"
  value       = var.subscription_id
}

output "resource_group_name" {
  description = "Lab のリソースグループ名"
  value       = azurerm_resource_group.study.name
}

output "key_vault_name" {
  description = "Lab 2 で作った Key Vault の名前 (ログ生成スクリプトで使う)"
  value       = azurerm_key_vault.study.name
}

output "key_vault_id" {
  description = "Key Vault のリソース ID。診断設定を確認するときの --resource に渡す"
  value       = azurerm_key_vault.study.id
}

output "key_vault_uri" {
  description = "Key Vault のデータプレーン URI。401 を意図的に出すときに直接叩く"
  value       = azurerm_key_vault.study.vault_uri
}

########################################
# 確認用サマリ
########################################

output "next_steps" {
  description = "apply 後にやること"
  value       = <<-EOT

    ✅ ログを出す Azure リソースができました。

      Resource Group : ${azurerm_resource_group.study.name}
      Key Vault      : ${azurerm_key_vault.study.name}
      タグフィルタ    : ${var.log_forward_tag_key}:${var.log_forward_tag_value}

    ⚠ 次は転送設定ですが、その前に必ず対象範囲を確認してください。

      Automated Log Forwarding はサブスクリプション単位でしか絞れません。
      タグフィルタ無しで進めると、このサブスクリプションの
      無関係なリソースにも診断設定が付き、課金が発生します。

      1. 対象の事前確認: ./scripts/az-forward-preview.sh
      2. 転送のセットアップ: docs/04-lab2-forwarding.md の「手順 2」から

  EOT
}
