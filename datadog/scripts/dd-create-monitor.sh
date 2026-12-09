#!/usr/bin/env bash
#
# Lab 4: Key Vault の可用性モニターを作る (CLI 版)
#
#   POST /api/v1/monitor
#
# GUI の「New Monitor」画面と、この JSON のフィールドの対応を読むのが目的です。
#
# 使い方:
#   source scripts/00-env.sh
#   ./scripts/dd-create-monitor.sh            # 可用性モニターを作る
#   ./scripts/dd-create-monitor.sh errors     # 4xx エラー検知モニターを作る
#   ./scripts/dd-create-monitor.sh existence  # リソース消失モニターを作る

source "$(dirname "$0")/_common.sh"

require_cmd curl jq
require_dd_env

KIND="${1:-availability}"

# 共有サブスクリプションでは他案件の Key Vault も同じメトリクス名で届く。
# {*} のままだと、それらが劣化しただけでこの学習用モニターが鳴ってしまう。
SCOPE="$(lab_scope)"

# 通知先。00-env.sh の DD_NOTIFY に Datadog の @ メンションを書くと、
# 通知文の末尾に差し込まれる。空ならどこにも通知されず、画面でのみ確認する。
#
# Datadog は「@ で始まる文字列」だけを宛先として解釈する。
# @ を書き忘れるとただの本文になり、通知が飛ばないのに画面上は正常に見えるため
# 気づきにくい。先頭に @ が無い要素には自動で補う。
normalize_notify() {
  local -a parts out=()
  local t
  read -ra parts <<<"${1:-}"
  for t in "${parts[@]}"; do
    [[ -z "${t}" ]] && continue
    [[ "${t}" == @* ]] || t="@${t}"
    out+=("${t}")
  done
  printf '%s' "${out[*]:-}"
}

NOTIFY="$(normalize_notify "${DD_NOTIFY:-}")"

echo "モニターのスコープ: {${SCOPE}}"
if [[ -n "${NOTIFY}" ]]; then
  echo "通知先            : ${NOTIFY}"
else
  echo "通知先            : なし (Datadog の画面でのみ確認)"
  echo "                    メールなどに送るには 00-env.sh の DD_NOTIFY を設定します"
fi
echo

case "${KIND}" in
availability)
  PAYLOAD="$(
    jq -n --arg scope "${SCOPE}" '{
    name: "[Azure] Key Vault の可用性が低下しています",
    type: "metric alert",

    # avg(last_15m)   … 評価ウィンドウ。クラウドメトリクスの遅延を吸収するため 15 分
    # {resource_group:…} … この Lab のリソースグループだけに限定する
    # by {name}       … Key Vault ごとに個別に評価する
    # < 99            … critical のしきい値
    query: "avg(last_15m):avg:azure.keyvault_vaults.availability{\($scope)} by {name} < 99",

    message: (
      "{{#is_alert}}\n" +
      "Key Vault の可用性が {{value}}% に低下しています。\n\n" +
      "対象: {{name.name}}\n" +
      "リソースグループ: {{resource_group.name}}\n\n" +
      "確認手順:\n" +
      "1. Azure Portal で該当 Key Vault のメトリクスを確認\n" +
      "2. azure.keyvault_vaults.service_api_result を statuscode 別に見る\n" +
      "3. ネットワーク ACL / RBAC の変更履歴を確認\n" +
      "{{/is_alert}}\n\n" +
      "{{#is_recovery}}\n可用性が回復しました ({{value}}%)。\n{{/is_recovery}}"
    ),

    tags: ["source:azure", "service:keyvault", "env:study", "managed_by:curl"],

    options: {
      thresholds: { critical: 99, warning: 100 },

      # 疎なメトリクスではないので no-data 通知は使えるが、
      # 学習中に鳴らないよう今回はオフにしておく
      notify_no_data: false,

      # 新しく見つかった Key Vault を即評価しない (誤報防止)
      new_group_delay: 300,

      # 再通知しない
      renotify_interval: 0,

      include_tags: true
    }
  }'
  )"
  ;;

errors)
  PAYLOAD="$(
    jq -n --arg scope "${SCOPE}" '{
    name: "[Azure] Key Vault に 4xx エラーが出ています",
    type: "metric alert",

    # sum(last_15m) … カウント系なので「期間内の合計」で評価する
    # statuscodeclass:4xx … 401 / 403 / 404 などをまとめて拾う
    # > 10 … 単発の失敗では鳴らさず、継続的な失敗だけを拾う
    query: "sum(last_15m):sum:azure.keyvault_vaults.service_api_result{\($scope),statuscodeclass:4xx} by {name} > 10",

    message: (
      "{{#is_alert}}\n" +
      "Key Vault への呼び出しが {{value}} 件失敗しています (4xx)。\n\n" +
      "対象: {{name.name}}\n\n" +
      "よくある原因:\n" +
      "  - 401: クライアントの資格情報の期限切れ / 設定ミス\n" +
      "  - 403: RBAC ロールの割り当て漏れ\n" +
      "  - 404: 参照しているシークレット名の間違い\n\n" +
      "statuscode タグで内訳を見てください。\n" +
      "{{/is_alert}}\n\n" +
      "{{#is_recovery}}\n4xx が収まりました。\n{{/is_recovery}}"
    ),

    tags: ["source:azure", "service:keyvault", "env:study", "managed_by:curl"],

    options: {
      thresholds: { critical: 10, warning: 1 },

      # 4xx が 0 件のときも 0 という値が届くので、no-data にはならない
      notify_no_data: false,
      new_group_delay: 300,
      renotify_interval: 0,
      include_tags: true
    }
  }'
  )"
  ;;

existence)
  PAYLOAD="$(
    jq -n --arg scope "${SCOPE}" '{
    name: "[Azure] Key Vault が検出できません (監視経路の異常を含む)",
    type: "metric alert",

    # azure.*.count は Datadog がリソース一覧から独自に作るメトリクス。
    # これが 1 を下回るのは「リソース削除」「ロール割り当て喪失」
    # 「インテグレーション設定の破損」のいずれか。
    query: "avg(last_15m):avg:azure.keyvault_vaults.count{\($scope)} < 1",

    message: (
      "{{#is_alert}}\n" +
      "Key Vault が Datadog から見えなくなりました。\n\n" +
      "次のいずれかが起きている可能性があります:\n" +
      "  - Key Vault が削除された\n" +
      "  - Monitoring Reader のロール割り当てが外された\n" +
      "  - Azure インテグレーションの設定が壊れた\n" +
      "    → Integrations → Microsoft Azure の errors を確認\n" +
      "{{/is_alert}}"
    ),

    tags: ["source:azure", "service:keyvault", "env:study", "managed_by:curl"],

    options: {
      thresholds: { critical: 1 },
      notify_no_data: true,
      no_data_timeframe: 60,
      new_group_delay: 300,
      renotify_interval: 0,
      include_tags: true
    }
  }'
  )"
  ;;

*)
  die "使い方: $0 {availability|errors|existence}"
  ;;
esac

# 通知先が設定されていれば、通知文の末尾に @ メンションを足す。
# Datadog は message 内の @xxx を宛先として解釈する。
if [[ -n "${NOTIFY}" ]]; then
  PAYLOAD="$(jq --arg n "${NOTIFY}" '.message += "\n\n" + $n' <<<"${PAYLOAD}")"
fi

echo "=== 作成するモニター (${KIND}) ==="
echo "${PAYLOAD}" | jq .
echo

read -r -p "このモニターを作成しますか? [y/N] " answer || answer=""
[[ "${answer}" == "y" || "${answer}" == "Y" ]] || die "中止しました。"

RESULT="$(dd_api POST /api/v1/monitor "${PAYLOAD}")"
echo "${RESULT}" | jq '{id, name, query, overall_state}'

MONITOR_ID="$(echo "${RESULT}" | jq -r '.id')"
cat <<EOT

✅ 作成しました。

  URL     : https://app.${DD_SITE}/monitors/${MONITOR_ID}
  削除する : curl -sS -X DELETE "https://api.${DD_SITE}/api/v1/monitor/${MONITOR_ID}" \\
               -H "DD-API-KEY: \${DD_API_KEY}" -H "DD-APPLICATION-KEY: \${DD_APP_KEY}"

EOT
