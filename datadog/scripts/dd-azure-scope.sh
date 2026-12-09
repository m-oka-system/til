#!/usr/bin/env bash
#
# Lab 3: 収集するリソースプロバイダーを絞り込む / 戻す
#
#   PUT /api/v1/integration/azure
#
# ⚠ PUT は設定を「置き換える」API です。省略したフィールドは既定値に戻るので、
#    変えたい項目だけでなく、維持したい項目も毎回すべて送ります。
#
# 使い方:
#   source scripts/00-env.sh
#
#   # Key Vault だけ収集する (それ以外のプロバイダーは止める)
#   ./scripts/dd-azure-scope.sh narrow
#
#   # 全プロバイダー収集に戻す
#   ./scripts/dd-azure-scope.sh reset

source "$(dirname "$0")/_common.sh"

require_cmd curl jq terraform
require_dd_env

MODE="${1:-}"
TENANT_ID="$(tf_out datadog_tenant_name)"
CLIENT_ID="$(tf_out datadog_client_id)"

case "${MODE}" in
narrow)
  # metrics_enabled_default = false
  #   → resource_provider_configs に書いていないプロバイダーは収集しない
  # そのうえで Microsoft.KeyVault だけを明示的に有効化する
  PAYLOAD="$(jq -n --arg t "${TENANT_ID}" --arg c "${CLIENT_ID}" '{
      tenant_name: $t,
      client_id: $c,
      secretless_auth_enabled: true,
      metrics_enabled: true,
      metrics_enabled_default: false,
      resource_collection_enabled: true,
      custom_metrics_enabled: false,
      automute: false,
      resource_provider_configs: [
        { namespace: "Microsoft.KeyVault", metrics_enabled: true }
      ]
    }')"
  ;;
reset)
  PAYLOAD="$(jq -n --arg t "${TENANT_ID}" --arg c "${CLIENT_ID}" '{
      tenant_name: $t,
      client_id: $c,
      secretless_auth_enabled: true,
      metrics_enabled: true,
      metrics_enabled_default: true,
      resource_collection_enabled: true,
      custom_metrics_enabled: false,
      automute: false,
      resource_provider_configs: []
    }')"
  ;;
*)
  die "使い方: $0 {narrow|reset}"
  ;;
esac

echo "=== 送信するリクエストボディ (${MODE}) ==="
echo "${PAYLOAD}" | jq .
echo

read -r -p "この内容で更新しますか? [y/N] " answer || answer=""
[[ "${answer}" == "y" || "${answer}" == "Y" ]] || die "中止しました。"

dd_api PUT /api/v1/integration/azure "${PAYLOAD}" | jq .

echo
echo "✅ 更新しました。./scripts/dd-azure-list.sh で反映を確認してください。"
echo "   収集が止まったプロバイダーのメトリクスは、新しい点が来なくなります"
echo "   (過去のデータは消えません)。"
