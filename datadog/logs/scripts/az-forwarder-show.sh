#!/usr/bin/env bash
#
# Lab 2 / 手順 4: Automated Log Forwarding が Azure に何を作ったかを確認する。
#
# Datadog API ではなく az CLI を叩きます。
#
# 「自分は Terraform に 1 行も書いていないのに、これだけのものが建っている」
# を自分の目で確かめるのが目的です。
#
# 見るもの:
#   1. ログフォワーダー用の Storage Account  (名前が ddlogstorage で始まる)
#   2. Container Apps jobs                  (コントロールプレーン + フォワーダー)
#   3. Key Vault に付いた診断設定            ← 自分では付けていない
#
# 使い方:
#   ./scripts/az-forwarder-show.sh

source "$(dirname "$0")/_common.sh"

require_cmd az jq

SUB_NAME="$(az account show --query name -o tsv 2>/dev/null)" || die "az login してください。"

cat <<EOT
=== Automated Log Forwarding が作ったものを確認します ===

  サブスクリプション : ${SUB_NAME}

EOT

########################################
# 1. フォワーダー用の Storage Account
########################################

echo "--- 1. Storage Account (2 種類ある) ---"
echo
echo "  ddlogstorage* : あなたのリソースログの中継地点 (コンテナ dd-forwarder)"
echo "  lfostorage*   : コントロールプレーンの状態 (コンテナ control-plane-cache)"
echo
echo "  Datadog は転送先に Event Hub ではなく Storage Account を使います。"
echo "  公式も「save costs by using a storage account rather than an event hub」"
echo "  と書いています。"
echo

DDSTORAGE="$(az storage account list \
  --query "[?starts_with(name, 'ddlogstorage') || starts_with(name, 'lfostorage')].{name:name, rg:resourceGroup, loc:location}" \
  -o json 2>/dev/null || echo '[]')"

if [[ "$(echo "${DDSTORAGE}" | jq 'length')" -eq 0 ]]; then
  echo "  (見つかりません)"
  echo
  echo "  まだデプロイしていないか、コントロールプレーンが回りきっていません。"
else
  echo "${DDSTORAGE}" | jq -r '.[] | "  " + .loc + "  " + .rg + "  " + .name'
fi
echo

########################################
# 2. Container Apps jobs
########################################

echo "--- 2. Container Apps jobs (コントロールプレーン + フォワーダー) ---"
echo
echo "  2026-08-03 以降の新規デプロイは Container Apps jobs で動きます。"
echo "  それより前に作ったものは Azure Functions のコントロールプレーンのままで、"
echo "  更新しても自動では変わりません (移行スクリプトが別にあります)。"
echo
echo "  役割ごとに別のジョブになっています:"
echo "    resources-task      リソースを列挙する          (5 分ごと)"
echo "    diag-settings-task  診断設定を付ける            (5 分ごと)"
echo "    scaling-task        フォワーダーをスケールする   (5 分ごと)"
echo "    deployer-task       フォワーダーをデプロイする   (30 分ごと)"
echo "    dd-log-forwarder    ログを Datadog に送る本体    (1 分ごと / リージョンごと)"
echo
echo "  前 4 つはジョブごとの SystemAssigned マネージド ID で Azure を操作します。"
echo "  dd-log-forwarder だけは ID を持たず、API キーで Datadog に送ります。"
echo

if ! az containerapp job list -o none 2>/dev/null; then
  cat <<'EOT'
  ⚠ az containerapp 拡張が入っていないか、権限が足りません。

    拡張を入れる:
      az extension add --name containerapp

EOT
else
  JOBS="$(az containerapp job list \
    --query '[].{name:name, rg:resourceGroup, loc:location, cron:properties.configuration.scheduleTriggerConfig.cronExpression}' \
    -o json 2>/dev/null || echo '[]')"

  if [[ "$(echo "${JOBS}" | jq 'length')" -eq 0 ]]; then
    echo "  (見つかりません)"
  else
    echo "${JOBS}" | jq -r '.[] | "  " + .loc + "  " + ((.cron // "-") | . + (" " * (12 - length))) + "  " + .name'
    echo
    echo "  件数: $(echo "${JOBS}" | jq 'length')"
  fi
fi
echo

########################################
# 3. 診断設定 (自分では付けていないもの)
########################################

echo "--- 3. Key Vault に付いた診断設定 ---"
echo
echo "  ⚠ ここが Lab 2 のいちばん大事な確認です。"
echo "    terraform/main.tf には azurerm_monitor_diagnostic_setting を"
echo "    1 つも書いていません。それでも診断設定が付いているはずです。"
echo "    付けたのは Datadog のコントロールプレーンです。"
echo

KV_ID="$(terraform -chdir="${TF_DIR}" output -raw key_vault_id 2>/dev/null)" || KV_ID=""

if [[ -z "${KV_ID}" ]]; then
  echo "  terraform output が取れません。terraform apply 済みか確認してください。"
else
  DIAG="$(az monitor diagnostic-settings list --resource "${KV_ID}" -o json 2>/dev/null || echo '{"value":[]}')"
  DIAG_COUNT="$(echo "${DIAG}" | jq '(.value? // .) | length')"

  if [[ "${DIAG_COUNT}" -eq 0 ]]; then
    cat <<'EOT'
  (診断設定はまだ付いていません)

  コントロールプレーンは定期実行なので、デプロイ直後は付いていません。
  数分〜十数分待ってから再実行してください。

  いつまでも付かない場合に疑うこと:
    1. タグフィルタがこの Key Vault のタグと一致していない
       → ./scripts/az-forward-preview.sh で確認
    2. 選んだサブスクリプションが違う
    3. Monitoring Contributor ロールが足りず、診断設定を付けられない
EOT
  else
    echo "${DIAG}" | jq -r '
      (.value? // .)[]
      | "  名前: " + .name
        + "\n    転送先 Storage : " + ((.storageAccountId // "-") | split("/") | last)
        + "\n    有効なカテゴリ : " + ([(.logs // [])[] | select(.enabled) | .category // .categoryGroup] | join(", ") | if . == "" then "(なし)" else . end)
        + "\n    メトリクスも送る: " + ([(.metrics // [])[] | select(.enabled)] | length | if . > 0 then "はい" else "いいえ" end)
    '
    echo
    echo "  件数: ${DIAG_COUNT} 件 (1 リソースあたりの上限は 5 件)"

    if [[ "${DIAG_COUNT}" -gt 1 ]]; then
      cat <<'EOT'

  ⚠ 2 件以上あります。lab2-manual-diag.tf を apply した状態ですね。
    同じログが 2 つの Storage に二重に書き込まれており、
    Azure 側のエクスポート料金と Storage 料金が二重になっています。
    (Datadog の取り込みは 2 倍になりません。Datadog は自分が付けた設定の
     Storage だけを読むためです)
EOT
    fi
  fi
fi

cat <<EOT

次にやること:

  1. ログを発生させる
       ./scripts/gen-keyvault-audit.sh 10
  2. 届くまで待つ (初回は公式で最大 90 分)
       ./scripts/dd-search-logs.sh wait

  後片付けのときは、ここで見えた 3 つすべてを消す必要があります。
  とくに診断設定の消し忘れが課金を引きずります。
  → docs/08-cleanup.md と ./scripts/az-diag-settings.sh

EOT
