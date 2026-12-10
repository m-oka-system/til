#!/usr/bin/env bash
#
# Lab 1 / 手順 4 (CLI 版)
# Terraform で作ったアプリ登録を Datadog に「シークレットなしで」登録する。
#
#   POST /api/v1/integration/azure
#
# ポイントは secretless_auth_enabled: true。
# これを true にすると client_secret を送る必要がなくなり、
# Datadog は Azure のフェデレーション資格情報経由で短命トークンを取得する。
#
# 使い方:
#   source scripts/00-env.sh
#   ./scripts/dd-azure-create.sh

source "$(dirname "$0")/_common.sh"

require_cmd curl jq terraform
require_dd_env

PAYLOAD="$(tf_out datadog_api_payload)"

echo "=== 送信するリクエストボディ ==="
echo "${PAYLOAD}" | jq .
echo

read -r -p "この内容で Datadog に登録しますか? [y/N] " answer || answer=""
[[ "${answer}" == "y" || "${answer}" == "Y" ]] || die "中止しました。"

echo
echo "=== POST ${DD_API}/api/v1/integration/azure ==="
dd_api POST /api/v1/integration/azure "${PAYLOAD}" | jq .

cat <<'EOT'

✅ 登録しました。

  - 空の JSON ({}) が返ってくれば成功です。
  - メトリクスは通常 10 分以内に流れ始めます (収集は約 2 分間隔)。
  - 設定内容の確認:   ./scripts/dd-azure-list.sh
  - メトリクスの確認: ./scripts/dd-check-metrics.sh

EOT
