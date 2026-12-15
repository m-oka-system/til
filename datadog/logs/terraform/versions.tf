terraform {
  required_version = ">= 1.9"

  required_providers {
    # Azure のリソース (リソースグループ / Key Vault / Storage / Web App) を作る
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.16"
    }

    # グローバルに一意な名前 (Key Vault / Storage) を作るためのサフィックス生成
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

# ---- azuread プロバイダーを入れていない理由 ----
#
# メトリクス教材 (../../metrics/terraform/versions.tf) には azuread が入っていた。
# Datadog が Azure Monitor の API を「読みに来る」ため、Datadog が名乗るための
# Entra ID アプリ登録と Monitoring Reader ロールが必要だったからである。
#
# ログは逆向きに流れる。Azure 側に建てたフォワーダーが API キーを使って
# Datadog に「送りに行く」ので、Datadog に渡す権限が存在しない。
# したがってロール割り当ても OIDC フェデレーションも不要になる。
#
# ただしアプリ登録そのものは 1 件だけ必要になる。Datadog UI の
# 「Configure Log Forwarding」の導線が Azure インテグレーションの
# タイル上にあり、アプリ登録が 0 件だと表示されないためである。
# これはセットアップ導線の都合で、ログの転送経路とは無関係。
# ロールを付ける必要もないので、ここでは Terraform の対象にしていない。
# 詳しくは docs/04-lab2-forwarding.md の手順 3 を参照。
#
# もう 1 つの例外は Lab 4 のログアーカイブ (Azure Blob への長期保管) で、
# ここだけは Datadog がストレージに書きに来るためアプリ登録が必要になる。
# ただしそれは「既存のアプリ登録にロールを足す」だけなので
# azurerm_role_assignment で済み、azuread プロバイダーは要らない。
# 詳しくは lab4-archive.tf.disabled を参照。
