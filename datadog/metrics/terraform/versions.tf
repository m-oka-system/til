terraform {
  required_version = ">= 1.9"

  required_providers {
    # Azure のリソース (リソースグループ / Key Vault / Storage など) を作る
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.16"
    }

    # Microsoft Entra ID (旧 Azure AD) のアプリ登録とフェデレーション資格情報を作る
    azuread = {
      source  = "hashicorp/azuread"
      version = "~> 3.10"
    }

    # グローバルに一意な名前 (Key Vault / Storage) を作るためのサフィックス生成
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}
