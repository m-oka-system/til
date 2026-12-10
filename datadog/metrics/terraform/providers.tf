provider "azurerm" {
  # azurerm 4.x 以降は subscription_id の明示が必須。
  # 環境変数 ARM_SUBSCRIPTION_ID でも渡せるが、学習用なので tfvars で明示する。
  subscription_id = var.subscription_id

  features {
    key_vault {
      # ---- 学習用の設定 ----
      # Key Vault は delete しても「論理削除 (soft delete)」状態で残り、
      # 同じ名前を作り直せない。学習では作って壊すのを繰り返すので、
      # destroy 時に完全削除 (purge) し、名前を再利用できるようにしておく。
      # 本番環境では false のままにすること。
      purge_soft_delete_on_destroy    = true
      recover_soft_deleted_key_vaults = true
    }
  }
}

provider "azuread" {
  # null のままなら `az login` した現在のテナントが使われる
  tenant_id = var.tenant_id
}
