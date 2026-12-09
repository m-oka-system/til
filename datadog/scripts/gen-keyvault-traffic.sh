#!/usr/bin/env bash
#
# Lab 1 / 手順 6: Key Vault のメトリクスを動かす。
#
# Key Vault の ServiceApiHit / ServiceApiLatency / Availability は
# 「データプレーン API を叩いたとき」にだけ値が出ます。
# 作っただけの Key Vault はほぼ無反応なので、意図的に API を叩いて
# グラフが動くところを観察します。
#
# 叩くのは list 系の読み取り API だけです。
# シークレットの作成も保存もしないので、Key Vault の中身は空のままです。
#
# 使い方:
#   ./scripts/gen-keyvault-traffic.sh          # 既定 60 回
#   ./scripts/gen-keyvault-traffic.sh 200      # 回数を指定

source "$(dirname "$0")/_common.sh"

require_cmd az terraform

ITERATIONS="${1:-60}"
VAULT_NAME="$(tf_out key_vault_name)"

echo "Key Vault: ${VAULT_NAME}"
echo "読み取り API を ${ITERATIONS} 回ずつ叩きます (1 周 3 コール)。"
echo

for i in $(seq 1 "${ITERATIONS}"); do
  # いずれもメタデータの読み取りのみ。値は取得しない
  az keyvault secret list      --vault-name "${VAULT_NAME}" -o none 2>/dev/null || true
  az keyvault key list         --vault-name "${VAULT_NAME}" -o none 2>/dev/null || true
  az keyvault certificate list --vault-name "${VAULT_NAME}" -o none 2>/dev/null || true

  printf '\r  %3d / %3d 周 (%d コール)' "${i}" "${ITERATIONS}" "$((i * 3))"
done

cat <<EOT


✅ 完了しました ($((ITERATIONS * 3)) コール)。

Datadog 側での見え方:
  - 収集は約 2 分間隔なので、グラフに出るまで 2〜10 分ほど待ちます
  - Metrics Explorer で次を見てみてください

      azure.keyvault_vaults.service_api_hit      (叩いた回数だけ跳ね上がる)
      azure.keyvault_vaults.service_api_latency  (レイテンシ)
      azure.keyvault_vaults.availability         (成功率。100 のままが正常)
      azure.keyvault_vaults.service_api_result   (結果の内訳。
                                                  権限不足なら 403 が見える)

  - CLI で確認する場合:
      ./scripts/dd-check-metrics.sh query 'sum:azure.keyvault_vaults.service_api_hit{resource_group:rg-ddstudy-datadog}'
EOT
