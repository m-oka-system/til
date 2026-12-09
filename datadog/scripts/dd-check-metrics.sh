#!/usr/bin/env bash
#
# メトリクスが本当に Datadog に届いているかを CLI で確認する。
# GUI の Metrics Explorer と同じことを API でやるだけなので、
# 「画面の操作に自信がない」段階の答え合わせに便利です。
#
# 使い方:
#   source scripts/00-env.sh
#
#   # 直近 1 時間に届いた azure.* メトリクス名を一覧する
#   ./scripts/dd-check-metrics.sh list
#
#   # 特定のメトリクスの時系列を取る
#   ./scripts/dd-check-metrics.sh query 'sum:azure.keyvault_vaults.service_api_hit{resource_group:rg-ddstudy-datadog}'
#
#   # 既定のクエリ (Key Vault の API ヒット数) を取る
#   # スコープは terraform output のリソースグループに自動で絞られる
#   ./scripts/dd-check-metrics.sh query

source "$(dirname "$0")/_common.sh"

require_cmd curl jq
require_dd_env

MODE="${1:-list}"
FROM="$(($(date +%s) - 3600))"
TO="$(date +%s)"

case "${MODE}" in
list)
  echo "=== 直近 1 時間にアクティブだった azure.* メトリクス ==="
  dd_api GET "/api/v1/metrics?from=${FROM}" \
    | jq -r '.metrics[] | select(startswith("azure."))' \
    | sort \
    | sed 's/^/  /'
  echo
  echo "(何も出ない場合は docs/07-troubleshooting.md を参照)"
  ;;

query)
  # ${var:-既定値} は最初の } で展開が終わる。既定値にクエリの {スコープ} を
  # 直接書くとそこで切れて、残りがリテラルとして後ろに付いてしまう。
  # いったん別変数に入れてから参照する。
  DEFAULT_QUERY="sum:azure.keyvault_vaults.service_api_hit{$(lab_scope)}"
  QUERY="${2:-${DEFAULT_QUERY}}"
  echo "=== ${QUERY} (直近 1 時間) ==="
  # 「収集が止まったか」を目で判断できるようにする。
  # API はエポックミリ秒しか返さないので、現地時刻と「何分前か」に変換して出す。
  # 値が null の点 (まだ埋まっていない区間) は無視して最後の実データを探す。
  dd_api GET "/api/v1/query?from=${FROM}&to=${TO}&query=$(jq -rn --arg q "${QUERY}" '$q|@uri')" \
    | jq '{
        status,
        query,
        series_count: (.series | length),
        series: [
          .series[]?
          | (.pointlist | map(select(.[1] != null))) as $pts
          | ($pts | last) as $lp
          | {
              scope,
              point_count: ($pts | length),
              last_value: (if $lp then $lp[1] else null end),
              last_time:  (if $lp then ($lp[0] / 1000 | strflocaltime("%Y-%m-%d %H:%M:%S")) else null end),
              age_min:    (if $lp then ((now - ($lp[0] / 1000)) / 60 | floor) else null end)
            }
        ]
      }'
  echo
  cat <<'EOT'
読み方:
  age_min … 最後のデータ点が何分前か。
            0〜10 分  → 収集できている (Azure 側の遅延で数分ずれるのは正常)
            それ以上  → 収集が止まっている可能性がある。実行し直して
                        age_min が増え続けるなら確定
  series_count が 0 … まだデータが来ていないか、クエリのメトリクス名が違う
EOT
  ;;

*)
  die "使い方: $0 {list|query [metric query]}"
  ;;
esac
