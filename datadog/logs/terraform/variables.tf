########################################
# Azure 側の基本設定
########################################

variable "subscription_id" {
  type        = string
  description = "ログを収集する Azure サブスクリプション ID。`az account show --query id -o tsv` で確認できる。"
}

variable "tenant_id" {
  type        = string
  description = "Microsoft Entra ID のテナント ID。null なら `az login` 済みのテナントが使われる。"
  default     = null
}

variable "location" {
  type        = string
  description = <<-EOT
    リソースを作るリージョン。

    ログでは、メトリクスのとき以上にリージョンが重要になる。

      1. 診断設定の転送先 (Storage Account) は、ログを出すリソースと
         同じリージョンでなければならない。Azure の制約である。
      2. Automated Log Forwarding のフォワーダーは「診断設定を持つリソースが
         存在するリージョンごと」に建つ。リージョンを散らすと
         Container Apps jobs の数が増え、固定費がその分増える。

    学習用途ではリージョンを 1 つに揃えておくこと。
  EOT
  default     = "japaneast"
}

variable "prefix" {
  type        = string
  description = <<-EOT
    リソース名の先頭に付ける短い識別子 (英小文字と数字のみ、2〜10 文字程度)。

    既定値をメトリクス教材の `ddstudy` ではなく `ddlogs` にしてある。
    同じサブスクリプションで 2 つの教材を同時に動かしても
    リソース名とリソースグループ名が衝突しないようにするため。
  EOT
  default     = "ddlogs"

  validation {
    condition     = can(regex("^[a-z0-9]{2,10}$", var.prefix))
    error_message = "prefix は英小文字と数字のみ、2〜10 文字で指定してください (Storage アカウント名の制約に合わせています)。"
  }
}

variable "tags" {
  type        = map(string)
  description = <<-EOT
    すべてのリソースに付ける基本タグ。

    Azure のタグはログ収集では 2 つの役割を持つ。

      1. Datadog 側でログのタグになり、Log Explorer の絞り込みに使える
         (メトリクスと同じ)
      2. Automated Log Forwarding の「タグフィルタ」の判定材料になる
         ← ログ特有。こちらが今回の主役

    2 の判定に使うタグはここには書かない。
    log_forward_tag_key / log_forward_tag_value で別に定義し、
    main.tf の locals でマージする (タグフィルタの値と実際のタグが
    食い違わないよう、1 箇所で管理するため)。
  EOT
  default = {
    env        = "study"
    managed_by = "terraform"
    purpose    = "datadog-azure-logs-lab"
  }
}

########################################
# Automated Log Forwarding のタグフィルタ
#
# ⚠ ここがログ教材でいちばん重要な変数である。
#
# Automated Log Forwarding は「選んだサブスクリプションのリソースを
# discover して診断設定を自動で付ける」仕組みで、リソースグループ単位では
# 絞れない。制御手段はタグフィルタだけである。
#
# タグフィルタを設定せずにデプロイすると、このサブスクリプションにある
# 無関係なリソース (メトリクス教材のリソースや他案件のリソース) にも
# 診断設定が付き、意図しない取り込み課金が発生する。
########################################

variable "log_forward_tag_key" {
  type        = string
  description = <<-EOT
    Automated Log Forwarding のタグフィルタに使うタグのキー。

    既定値を `datadog` にしていないのは意図的である。
    メトリクス教材は App Service Plan に `datadog = "true"` を付けているため、
    タグフィルタに `datadog:true` を指定すると
    メトリクス教材のリソースまで巻き込んでしまう。

    「どのタグで絞るかを決めること自体が設計作業である」というのが
    Lab 2 手順 2 の教材になっている。
  EOT
  default     = "dd_log_forward"
}

variable "log_forward_tag_value" {
  type        = string
  description = "タグフィルタに使うタグの値。Datadog UI には `<key>:<value>` の形で入力する。"
  default     = "true"
}

########################################
# Lab 3 以降で使うオプション
########################################

# ---- ログカテゴリを選ぶ変数を置いていない理由 ----
#
# 「AppServiceHTTPLogs だけ収集する」のようなスイッチが欲しくなるが、
# この教材が本線に採用する Automated Log Forwarding では置けない。
# 診断設定を付けるのは Datadog のコントロールプレーンであり、
# どのカテゴリを有効にするかもそちらが決めるためである。
#
# Terraform から制御できるのは「どのリソースを対象にするか」
# (= log_forward_tag_key / log_forward_tag_value) までで、
# 「そのリソースのどのログを出すか」は制御できない。
#
# カテゴリ単位で選びたい場合は診断設定を手で書くことになる。
# lab2-manual-diag.tf.disabled でその形を比較する。

variable "archive_principal_object_id" {
  type        = string
  description = <<-EOT
    Lab 4 のログアーカイブ用。
    Datadog の Azure インテグレーションに使っているアプリ登録の
    サービスプリンシパルのオブジェクト ID。

    メトリクス教材を実施済みなら次で取得できる。

      terraform -chdir=../../metrics/terraform output -raw datadog_service_principal_object_id

    null のままなら lab4-archive.tf のロール割り当てはスキップされる。
    アーカイブは読み物扱いなので、null でも Lab 1〜4 は完走できる。
  EOT
  default     = null
}
