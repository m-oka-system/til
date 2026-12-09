########################################
# Azure 側の基本設定
########################################

variable "subscription_id" {
  type        = string
  description = "監視対象の Azure サブスクリプション ID。`az account show --query id -o tsv` で確認できる。"
}

variable "tenant_id" {
  type        = string
  description = "Microsoft Entra ID のテナント ID。null なら `az login` 済みのテナントが使われる。"
  default     = null
}

variable "location" {
  type        = string
  description = "リソースを作るリージョン。"
  default     = "japaneast"
}

variable "prefix" {
  type        = string
  description = "リソース名の先頭に付ける短い識別子 (英小文字と数字のみ、2〜10 文字程度)。"
  default     = "ddstudy"

  validation {
    condition     = can(regex("^[a-z0-9]{2,10}$", var.prefix))
    error_message = "prefix は英小文字と数字のみ、2〜10 文字で指定してください (Storage アカウント名の制約に合わせています)。"
  }
}

variable "tags" {
  type        = map(string)
  description = <<-EOT
    すべてのリソースに付けるタグ。
    Azure のタグは Datadog 側で自動的にメトリクスのタグになるので、
    ここで付けた値は Datadog の Metrics Explorer で絞り込みに使える。
  EOT
  default = {
    env        = "study"
    managed_by = "terraform"
    purpose    = "datadog-azure-metrics-lab"
  }
}

########################################
# Datadog 連携用のアプリ登録 (Secretless Auth)
########################################

variable "datadog_app_display_name" {
  type        = string
  description = "Datadog 連携用に作る Entra ID アプリ登録の表示名。"
  default     = "datadog-azure-integration-study"
}

variable "datadog_oidc_issuer" {
  type        = string
  description = <<-EOT
    Datadog の OIDC 発行者 (issuer) URL。

    取得場所:
      Datadog UI → Integrations → Microsoft Azure → Configuration タブ
      → [+ Add New App Registration] → Terraform → Secretless Auth
    に表示される Issuer をそのままコピーする。

    この値は Datadog の組織ごと / サイトごとに異なるのでハードコードしない。
  EOT
}

variable "datadog_oidc_subject" {
  type        = string
  description = <<-EOT
    Datadog の OIDC サブジェクト (subject)。External ID とも呼ばれる。

    取得場所は datadog_oidc_issuer と同じ画面。
    issuer と subject の組み合わせが「この Datadog 組織だけを信頼する」という条件になるので、
    1 文字でも違うと認証が通らない。必ずコピー＆ペーストで入れること。
  EOT
}

########################################
# Lab 2 以降で使うオプション
########################################

variable "enable_webapp_traffic_tag" {
  type        = bool
  description = <<-EOT
    true にすると App Service Plan に `datadog:true` タグを付ける。
    Lab 3 で app_service_plan_filters (タグによる収集対象の絞り込み) を試すときに使う。
  EOT
  default     = true
}
