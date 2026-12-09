########################################
# 現在のログインコンテキスト
########################################

# `az login` しているユーザー / サービスプリンシパルの情報
data "azurerm_client_config" "current" {}

# 監視対象サブスクリプションの情報 (ロール割り当てのスコープに使う)
data "azurerm_subscription" "current" {}

# Key Vault / Storage の名前はグローバルに一意でなければならないので、
# ランダムなサフィックスを付けて衝突を避ける
resource "random_string" "suffix" {
  length  = 6
  lower   = true
  upper   = false
  numeric = true
  special = false
}

########################################
# Lab 1: リソースグループ
########################################

resource "azurerm_resource_group" "study" {
  name     = "rg-${var.prefix}-datadog"
  location = var.location
  tags     = var.tags
}

########################################
# Lab 1: Key Vault
#
# なぜ Key Vault から始めるのか:
#   - Standard SKU は「存在するだけ」では課金されない (API 操作数ベースの課金で、
#     学習で叩く数十〜数百リクエストでは実質 0 円)
#   - Datadog 側でもホストとしてカウントされないので Datadog の請求も増えない
#   - データプレーン API を叩くとすぐにメトリクスが動くので、
#     「操作 → メトリクス」の因果関係が体感しやすい
########################################

resource "azurerm_key_vault" "study" {
  name                = "kv-${var.prefix}-${random_string.suffix.result}"
  location            = azurerm_resource_group.study.location
  resource_group_name = azurerm_resource_group.study.name
  tenant_id           = data.azurerm_client_config.current.tenant_id
  sku_name            = "standard"

  # アクセスポリシーではなく Azure RBAC で権限管理する (今どきの推奨)
  rbac_authorization_enabled = true

  # 学習用: 作り直しやすいよう保持期間は最短、purge protection は無効
  soft_delete_retention_days = 7
  purge_protection_enabled   = false

  tags = var.tags
}

# 自分自身に Key Vault Reader を付与する。
# `az keyvault secret list` などのデータプレーン API を実行できるようになり、
# Lab 1 のトラフィック生成 (= メトリクスを動かす) に使える。
#
# 補足: 権限がなくても API コール自体は ServiceApiHit にカウントされる。
# つまり 403 でもメトリクスは出る。これはトラブルシュートの良い材料になる。
resource "azurerm_role_assignment" "me_key_vault_reader" {
  scope                = azurerm_key_vault.study.id
  role_definition_name = "Key Vault Reader"
  principal_id         = data.azurerm_client_config.current.object_id
}
