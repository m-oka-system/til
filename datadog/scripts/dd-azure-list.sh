#!/usr/bin/env bash
#
# Datadog に登録済みの Azure インテグレーション設定を一覧する。
#
#   GET /api/v1/integration/azure
#
# 見るべきフィールド:
#   secretless_auth_enabled … true なら シークレットレス認証で動いている
#   errors                  … 認証や権限の失敗がここに出る (空なら健康)
#   metrics_enabled         … メトリクス収集が有効か
#   resource_provider_configs … Lab 3 で設定する収集対象の絞り込み
#
# 使い方:
#   source scripts/00-env.sh
#   ./scripts/dd-azure-list.sh

source "$(dirname "$0")/_common.sh"

require_cmd curl jq
require_dd_env

CURL_ERR="$(mktemp)"
trap 'rm -f "${CURL_ERR}"' EXIT

if ! BODY="$(dd_api GET /api/v1/integration/azure 2>"${CURL_ERR}")"; then
  # Azure インテグレーションが 1 つも登録されていないと、この API は
  # 空配列ではなく 400 を返す。Lab 1 の前なら正常な状態なので区別して伝える。
  # (この場合は curl 自身の "error: 400" は紛らわしいので表示しない)
  if printf '%s' "${BODY}" | grep -q 'not yet installed'; then
    cat >&2 <<'EOS'
Datadog にはまだ Azure インテグレーションが 1 つも登録されていません。
Lab 1 の「手順 4. Datadog に Azure を登録する」より前なら、これが正常な状態です。

補足: このメッセージが出た時点で、API キーとアプリケーションキーの認証は通っています。
      キーや DD_SITE が誤っている場合は、この手前で 403 Forbidden になります。
EOS
    exit 0
  fi
  cat "${CURL_ERR}" >&2
  [[ -n "${BODY}" ]] && echo "Datadog API エラー: ${BODY}" >&2
  exit 1
fi

printf '%s' "${BODY}" | jq '
  map({
    tenant_name,
    client_id,
    secretless_auth_enabled,
    metrics_enabled,
    metrics_enabled_default,
    resource_collection_enabled,
    custom_metrics_enabled,
    automute,
    app_service_plan_filters,
    host_filters,
    resource_provider_configs,
    errors
  })
'
