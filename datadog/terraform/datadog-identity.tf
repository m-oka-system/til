########################################
# Datadog が Azure を読むための「身分証」を作る
#
# 構成は 4 つだけ:
#   1. アプリ登録        … Datadog が名乗る相手 (client_id の持ち主)
#   2. サービスプリンシパル … そのアプリの「このテナントでの実体」。ロールはここに付く
#   3. フェデレーション資格情報 … 「Datadog の OIDC トークンを信じる」という信頼設定
#   4. ロール割り当て     … Monitoring Reader をサブスクリプションに付与
#
# クライアントシークレット (= パスワード) はどこにも登場しない。
# 3 の信頼設定があるので、Datadog は毎回 Entra ID から短命トークンを受け取る。
########################################

data "azuread_client_config" "current" {}

# ---- 1. アプリ登録 ----
resource "azuread_application" "datadog" {
  display_name = var.datadog_app_display_name

  # 自テナントのみ。マルチテナントにする必要はない
  sign_in_audience = "AzureADMyOrg"

  description = "Datadog Azure integration (secretless / OIDC workload identity federation)"

  # 自分を所有者にしておく。所有者でないとフェデレーション資格情報を追加できない場合がある
  owners = [data.azuread_client_config.current.object_id]
}

# ---- 2. サービスプリンシパル ----
resource "azuread_service_principal" "datadog" {
  client_id = azuread_application.datadog.client_id
  owners    = [data.azuread_client_config.current.object_id]

  description = "Service principal for the Datadog Azure integration"
}

# ---- 3. フェデレーション資格情報 (ここが Secretless Auth の心臓部) ----
#
# issuer   : 「誰が発行したトークンなら信じるか」= Datadog の OIDC 発行者
# subject  : 「その発行者の中のどのワークロードか」= あなたの Datadog 組織
# audiences: 「そのトークンの宛先が Entra ID であること」の確認。Azure 側は固定値
resource "azuread_application_federated_identity_credential" "datadog" {
  application_id = azuread_application.datadog.id
  display_name   = "datadog-secretless-auth"
  description    = "Trust Datadog's OIDC issuer so that no client secret is needed"

  # Azure のワークロード ID フェデレーションでは常にこの固定値
  audiences = ["api://AzureADTokenExchange"]

  issuer  = var.datadog_oidc_issuer
  subject = var.datadog_oidc_subject
}

# ---- 4. ロール割り当て ----
#
# Monitoring Reader (43d0d8ad-25c7-4714-9337-8ba259a9fe05) の中身は
#   */read
#   Microsoft.OperationalInsights/workspaces/search/action
#   Microsoft.Support/*
# つまり「すべてのリソースのコントロールプレーン情報を読める」読み取り専用ロール。
# メトリクス取得にもリソース一覧の取得にもこれ 1 つで足りる。書き込みは一切できない。
resource "azurerm_role_assignment" "datadog_monitoring_reader" {
  scope                = data.azurerm_subscription.current.id
  role_definition_name = "Monitoring Reader"
  principal_id         = azuread_service_principal.datadog.object_id

  # 作成直後のサービスプリンシパルは Entra ID の複製が終わっておらず
  # "PrincipalNotFound" で失敗することがある。その確認をスキップする
  skip_service_principal_aad_check = true
}
