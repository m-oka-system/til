#!/usr/bin/env bash
#
# 第 8 章 (後片付け): Datadog 側の Azure インテグレーション登録を削除する。
#
#   DELETE /api/v1/integration/azure
#
# Azure リソースは消えません。Azure 側は terraform destroy で消します。
# 順番は「Datadog を外す → Azure を消す」が安全です
# (逆にすると Datadog が消えたリソースを読もうとして errors が溜まります)。
#
# 使い方:
#   source scripts/00-env.sh
#   ./scripts/dd-azure-delete.sh

source "$(dirname "$0")/_common.sh"

require_cmd curl jq terraform
require_dd_env

TENANT_ID="$(tf_out datadog_tenant_name)"
CLIENT_ID="$(tf_out datadog_client_id)"

PAYLOAD="$(jq -n --arg t "${TENANT_ID}" --arg c "${CLIENT_ID}" '{
    tenant_name: $t,
    client_id: $c
  }')"

echo "=== 削除対象 ==="
echo "${PAYLOAD}" | jq .
echo

read -r -p "この Azure インテグレーション登録を Datadog から削除しますか? [y/N] " answer || answer=""
[[ "${answer}" == "y" || "${answer}" == "Y" ]] || die "中止しました。"

dd_api DELETE /api/v1/integration/azure "${PAYLOAD}" | jq .

echo
echo "✅ Datadog 側の登録を削除しました。"
echo "   次に Azure リソースを消します: cd terraform && terraform destroy"
