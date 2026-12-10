#!/usr/bin/env bash
#
# Lab 4 / 手順 4: Logs to Metrics (ログから作るメトリクス)。
#
#   GET    /api/v2/logs/config/metrics
#   POST   /api/v2/logs/config/metrics
#   DELETE /api/v2/logs/config/metrics/{metric_id}
#
# ⚠ Logs to Metrics API は v2 です (インデックスとパイプラインは v1)。
#
# ---- 何のための機能なのか ----
#
# 「ログは捨てるが、件数だけは長期間残したい」を実現する仕組みです。
#
# ログの保持期間はせいぜい数日〜30 日ですが、メトリクスは 15 か月残ります。
# ここでメトリクスを作っておけば、
#
#   「3 日分の生ログ + 15 か月分の件数の推移」
#
# という組み合わせが作れます。しかも除外フィルタでインデックスから
# 落としたログでも、このメトリクスは動き続けます
# (取り込みの時点で計算されるため)。
#
# ⚠ Datadog のカスタムメトリクスとして課金されます。
#    group_by にカーディナリティの高い属性
#    (リクエスト ID、ユーザー ID、IP アドレスなど) を入れてはいけません。
#    組み合わせの数がそのまま課金対象のメトリクス数になります。
#
# 使い方:
#   source scripts/00-env.sh
#   ./scripts/dd-logs-metric.sh show
#   ./scripts/dd-logs-metric.sh create          # この Lab 用の 2 本を作る
#   ./scripts/dd-logs-metric.sh delete <metric_id>

source "$(dirname "$0")/_common.sh"

require_cmd curl jq
require_dd_env

MODE="${1:-show}"

case "${MODE}" in
show)
  echo "=== Logs to Metrics の一覧 ==="
  echo

  dd_api GET /api/v2/logs/config/metrics \
    | jq -r '
        if ((.data // []) | length) == 0 then
          "  (まだありません)"
        else
          (.data // [])[]
          | "  " + .id
            + "\n      集計    : " + ((.attributes.compute.aggregation_type // "-"))
            + (if .attributes.compute.path then "\n      対象属性: " + .attributes.compute.path else "" end)
            + "\n      フィルタ: " + ((.attributes.filter.query // "(すべて)"))
            + "\n      group_by: " + (((.attributes.group_by // []) | map(.path) | join(", ")) | if . == "" then "(なし)" else . end)
        end
      '

  cat <<EOT

ℹ GUI では Logs → Configuration → Generate Metrics で同じものが見えます:
     https://app.${DD_SITE}/logs/pipelines/generate-metrics

EOT
  ;;

create)
  SCOPE="$(log_scope)"

  cat <<EOT
=== この Lab 用に 2 本のメトリクスを作ります ===

  1. til.logs.keyvault.audit_count
       Key Vault の AuditEvent の件数。
       集計は count (件数を数えるだけ)。
       group_by に @resultType を入れて成功と失敗を分ける。

  2. til.logs.keyvault.duration_avg
       AuditEvent の durationMs の分布。
       集計は distribution (平均・パーセンタイルが取れる)。

  ⚠ group_by に @resultType を選んだ理由:
     取り得る値が Success / Failure の 2 つしかなく、
     カーディナリティが低いので課金が暴れません。

     逆に @callerIpAddress や @correlationId を入れてはいけません。
     値の種類がログの件数とほぼ同じになり、
     カスタムメトリクスの課金が爆発します。

  ⚠ 属性のパス (@resultType / @durationMs) はパイプライン適用後の
     形に依存します。実際のログ 1 件を開いて確認してください。
     違っていた場合はこのスクリプトの filter と path を直してください。
     (Lab 3 の手順 3 で扱います)

  フィルタのスコープ: ${SCOPE}

EOT

  read -r -p "この 2 本を作りますか? [y/N] " answer || answer=""
  [[ "${answer}" == "y" || "${answer}" == "Y" ]] || die "中止しました。"
  echo

  # 1 本目: 件数カウント
  PAYLOAD1="$(jq -n --arg q "${SCOPE}" '{
      data: {
        type: "logs_metrics",
        id: "til.logs.keyvault.audit_count",
        attributes: {
          compute: { aggregation_type: "count" },
          filter: { query: $q },
          group_by: [ { path: "@resultType", tag_name: "result_type" } ]
        }
      }
    }')"

  echo "--- 1. til.logs.keyvault.audit_count ---"
  echo "${PAYLOAD1}" | jq .
  echo
  dd_api POST /api/v2/logs/config/metrics "${PAYLOAD1}" | jq '.data.id' || true
  echo

  # 2 本目: 所要時間の分布
  PAYLOAD2="$(jq -n --arg q "${SCOPE}" '{
      data: {
        type: "logs_metrics",
        id: "til.logs.keyvault.duration_avg",
        attributes: {
          compute: {
            aggregation_type: "distribution",
            path: "@durationMs"
          },
          filter: { query: $q },
          group_by: [ { path: "@resultType", tag_name: "result_type" } ]
        }
      }
    }')"

  echo "--- 2. til.logs.keyvault.duration_avg ---"
  echo "${PAYLOAD2}" | jq .
  echo
  dd_api POST /api/v2/logs/config/metrics "${PAYLOAD2}" | jq '.data.id' || true

  cat <<EOT

✅ 作成しました。

  ⚠ メトリクスは「作った時点より後に届いたログ」から生成されます。
    過去のログには遡及しません。パイプラインと同じ性質です。

    だから値が出るまで新しいログを流す必要があります:
      ./scripts/gen-keyvault-audit.sh 10
      ./scripts/gen-keyvault-audit.sh denied 10

  数分後に Metrics Explorer で確認:
      https://app.${DD_SITE}/metric/explorer
      クエリ例: sum:til.logs.keyvault.audit_count{*} by {result_type}

  ここが面白いところです。
  このメトリクスは Lab 4 手順 6 で除外フィルタを入れて
  ログをインデックスから落としても、動き続けます。
  「ログは捨てたが件数は残っている」状態が作れます。

EOT
  ;;

delete)
  METRIC_ID="${2:-}"
  [[ -n "${METRIC_ID}" ]] || die "使い方: $0 delete <metric_id>  (一覧は $0 show)"

  echo "ℹ メトリクス '${METRIC_ID}' を削除します。"
  echo "  ⚠ 過去に生成されたメトリクスのデータは消えません。"
  echo "    新しいログからの生成が止まるだけです。"
  echo
  read -r -p "削除しますか? [y/N] " answer || answer=""
  [[ "${answer}" == "y" || "${answer}" == "Y" ]] || die "中止しました。"

  dd_api DELETE "/api/v2/logs/config/metrics/${METRIC_ID}" >/dev/null
  echo "✅ 削除しました。"
  ;;

*)
  die "使い方: $0 {show|create|delete <metric_id>}"
  ;;
esac
