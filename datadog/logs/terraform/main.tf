########################################
# 現在のログインコンテキスト
########################################

# `az login` しているユーザー / サービスプリンシパルの情報
data "azurerm_client_config" "current" {}

# ログ収集対象サブスクリプションの情報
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
# タグの組み立て
#
# 基本タグ (var.tags) に、Automated Log Forwarding のタグフィルタが
# 照合するタグを 1 つマージする。
#
# タグフィルタの文字列は outputs.tf の datadog_log_forwarding_tag_filter が
# 同じ変数から組み立てるので、「UI に入れた値」と「リソースに付いた値」が
# 食い違うことがない。この食い違いは
# 「設定したのにログが 1 件も来ない」の典型的な原因である。
########################################

locals {
  all_tags = merge(
    var.tags,
    { (var.log_forward_tag_key) = var.log_forward_tag_value }
  )
}

########################################
# Lab 2: リソースグループ
#
# メトリクス教材は rg-${prefix}-datadog を使う。
# こちらは -logs を付けて、同じサブスクリプションに両方あっても
# どちらの教材のものか名前で判別できるようにしている。
########################################

resource "azurerm_resource_group" "study" {
  name     = "rg-${var.prefix}-datadog-logs"
  location = var.location
  tags     = local.all_tags
}

########################################
# Lab 2: Key Vault (AuditEvent の発生源)
#
# なぜログ教材でも Key Vault から始めるのか:
#   - Standard SKU は「存在するだけ」では課金されない
#   - AuditEvent は「API を 1 回叩いたら 1 レコード」という対応なので、
#     発生するログの件数を完全に制御できる。
#     ログは取り込み量 (GB) 課金なので、最初の題材は
#     「量が読めるもの」でなければならない
#   - 1 レコードが 1〜2 KB 程度しかないので、数十件出しても課金は実質ゼロ
#   - Azure リソースログの共通スキーマ (time / resourceId / operationName /
#     category / resultType / properties) を素直に備えている教材向きの形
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

  tags = local.all_tags
}

# ---- 診断設定をここに書いていないことに注意 ----
#
# 「Key Vault を作ったのに、なぜ azurerm_monitor_diagnostic_setting が無いのか」
# と思ったはずである。それが Lab 2 の学習ポイントである。
#
# この教材が本線に採用する Automated Log Forwarding では、
# Datadog 側のコントロールプレーン (Azure Container Apps jobs) が
# サブスクリプションのリソースを discover して、
# 診断設定を自分で付けていく。だから Terraform では書かない。
#
# 「自分では 1 行も書いていないのに診断設定が付いている」状態を
# 自分の目で確認するのが Lab 2 手順 4 である。
#
# 手で書いた場合に何が起きるかは lab2-manual-diag.tf.disabled で比較する。

########################################
# Lab 2: 自分自身への権限付与
#
# ログを発生させるには Key Vault のデータプレーン API を叩く必要がある。
#
# ここで Key Vault Reader だけを付けるのは意図的である。
#
#   - `az keyvault secret list` (メタデータの一覧) → 成功する
#     → AuditEvent の resultType = Success
#   - `az keyvault secret show` (中身の読み取り)   → 403 で失敗する
#     → AuditEvent の resultType = Failure
#
# 1 つのロールのまま「成功するログ」と「失敗するログ」の両方を
# 作れるので、Lab 3 の status remapper と Lab 4 のアラートの題材になる。
# (scripts/gen-keyvault-audit.sh の denied サブコマンドがこれを使う)
########################################

resource "azurerm_role_assignment" "me_key_vault_reader" {
  scope                = azurerm_key_vault.study.id
  role_definition_name = "Key Vault Reader"
  principal_id         = data.azurerm_client_config.current.object_id
}
