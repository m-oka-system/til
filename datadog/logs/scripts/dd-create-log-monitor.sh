#!/usr/bin/env bash
#
# Lab 4 / 手順 1: ログモニター (アラート) を作る。
#
#   POST /api/v1/monitor      type: "log alert"
#
# GUI の「New Monitor → Logs」画面と、この JSON のフィールドの対応を
# 読むのが目的です。
#
# ---- メトリクスモニターとの違い ----
#
# メトリクスモニターのクエリは
#   sum(last_15m):sum:azure.keyvault_vaults.service_api_result{...} > 10
#
# ログモニターのクエリは
#   logs("<検索クエリ>").index("main").rollup("count").last("15m") > 10
#
# 「どのインデックスを数えるか」を明示するのがログ特有です。
# これが次の罠に直結します。
#
# ⚠ ログモニターは「インデックスされたログ」しか数えません。
#
#    - 除外フィルタ (Lab 4 手順 6) で落としたログでは鳴りません
#    - Flex Tier のログは評価対象外です
#    - 評価ウィンドウは最大 2 日です
#
#    「コスト削減のために除外フィルタを入れたら、アラートが鳴らなくなった」
#    というのがログ運用で最も多い事故です。
#    件数だけ残したい場合は Logs to Metrics を使います
#    (./scripts/dd-logs-metric.sh)。
#
# 使い方:
#   source scripts/00-env.sh
#   ./scripts/dd-create-log-monitor.sh                 # denied と同じ
#   ./scripts/dd-create-log-monitor.sh denied          # Key Vault の失敗を検知
#   ./scripts/dd-create-log-monitor.sh webapp-errors   # Web App のエラーを検知
#   ./scripts/dd-create-log-monitor.sh volume          # ログ量の急増を検知

source "$(dirname "$0")/_common.sh"

require_cmd curl jq
require_dd_env

KIND="${1:-denied}"
INDEX="${DD_LOGS_INDEX:-main}"

# 共有サブスクリプションでは他案件のリソースのログも同じ source で届く。
# `*` のままだと、それらが原因でこの学習用モニターが鳴ってしまう。
SCOPE="$(log_scope)"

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

echo "検索スコープ      : ${SCOPE}"
echo "インデックス      : ${INDEX}"
if [[ -n "${NOTIFY}" ]]; then
  echo "通知先            : ${NOTIFY}"
else
  echo "通知先            : なし (Datadog の画面でのみ確認)"
  echo "                    メールなどに送るには 00-env.sh の DD_NOTIFY を設定します"
fi
echo

case "${KIND}" in
denied)
  # Key Vault の失敗ログを検知する。
  #
  # ⚠ @resultType はパイプライン適用後の属性名である。
  #    実際のログ 1 件を開いて確認すること (Lab 3 手順 3)。
  #    違っていた場合、ここのクエリを直す必要がある。
  #    属性名に自信がない段階では status:error の方が安全。
  PAYLOAD="$(jq -n \
    --arg scope "${SCOPE}" \
    --arg idx "${INDEX}" \
    --arg notify "${NOTIFY}" '{
    name: "[Azure Logs] Key Vault への呼び出しが失敗しています",
    type: "log alert",

    # logs(...)      検索クエリ。Log Explorer に打つものと同じ構文
    # .index(...)    どのインデックスを数えるか。除外されたログは入らない
    # .rollup(count) 件数を数える
    # .last("15m")   評価ウィンドウ (最大 2 日)
    query: "logs(\"\($scope) @resultType:Failure\").index(\"\($idx)\").rollup(\"count\").last(\"15m\") > 5",

    message: (
      "{{#is_alert}}\n" +
      "Key Vault への呼び出しが 15 分間に {{value}} 件失敗しています。\n\n" +
      "よくある原因:\n" +
      "  - 401: Authorization ヘッダなしのアクセス\n" +
      "  - 403: RBAC ロールの割り当て漏れ (Key Vault Reader では中身は読めない)\n" +
      "  - 404: 参照しているシークレット名の間違い\n\n" +
      "通知に添付されたログサンプルの @operationName と\n" +
      "@properties.httpStatusCode を見てください。\n" +
      "{{/is_alert}}\n\n" +
      "{{#is_recovery}}\n失敗が収まりました。\n{{/is_recovery}}\n\n" +
      $notify
    ),

    tags: ["source:azure", "service:keyvault", "env:study", "managed_by:curl", "signal:logs"],

    options: {
      thresholds: { critical: 5, warning: 1 },

      # ログモニター特有の便利なオプション。
      # 通知に実際のログを数件添付してくれるので、
      # 「何が起きたか」を見るために Datadog を開く手間が減る。
      enable_logs_sample: true,

      # ⚠ ログは「何も起きていない = ログが 0 件」なので、
      #    no-data と正常の区別が付かない。
      #    メトリクスと違って 0 という値が届かないためである。
      #    だから notify_no_data は false にしておく。
      #    「ログが来ないこと」を検知したいなら、
      #    それ専用のモニターを別に作る (volume サブコマンド参照)。
      notify_no_data: false,

      new_group_delay: 300,
      renotify_interval: 0,
      include_tags: true
    }
  }')"
  ;;

webapp-errors)
  # Web App の HTTP エラーを検知する。
  # lab3-webapp.tf を有効化していることが前提。
  #
  # ⚠ 属性名 @http.status_code は「標準属性に寄せた後」の形である。
  #    Lab 3 手順 7 でリマップしていない場合、
  #    素の @ScStatus のままかもしれない。
  PAYLOAD="$(jq -n \
    --arg scope "${SCOPE}" \
    --arg idx "${INDEX}" \
    --arg notify "${NOTIFY}" '{
    name: "[Azure Logs] Web App に HTTP エラーが出ています",
    type: "log alert",

    query: "logs(\"@http.status_code:[400 TO 599]\").index(\"\($idx)\").rollup(\"count\").last(\"15m\") > 10",

    message: (
      "{{#is_alert}}\n" +
      "Web App で 15 分間に {{value}} 件の HTTP エラーが出ています。\n\n" +
      "確認すること:\n" +
      "  - @http.status_code の内訳 (4xx はクライアント側、5xx はサーバー側)\n" +
      "  - @http.url でどのパスに集中しているか\n" +
      "  - F1 (Free) プランの場合、1 日の CPU 時間上限に達すると 403 が出る\n" +
      "{{/is_alert}}\n\n" +
      "{{#is_recovery}}\nHTTP エラーが収まりました。\n{{/is_recovery}}\n\n" +
      $notify
    ),

    tags: ["source:azure", "service:appservice", "env:study", "managed_by:curl", "signal:logs"],

    options: {
      thresholds: { critical: 10, warning: 3 },
      enable_logs_sample: true,
      notify_no_data: false,
      new_group_delay: 300,
      renotify_interval: 0,
      include_tags: true
    }
  }')"
  ;;

volume)
  # ログ量そのものを監視する。
  #
  # ⚠ これがログ運用でいちばん重要なモニターである。
  #
  #    ログは「入れた分だけ課金」なので、量の暴走がそのまま請求に跳ねる。
  #    サービス側の不具合でエラーログが大量に出た、デバッグログを
  #    本番で有効にしたまま忘れた、といった事故が典型。
  #
  #    「異常を検知するモニター」ではなく
  #    「請求を守るモニター」として先に作っておくべきものである。
  PAYLOAD="$(jq -n \
    --arg scope "${SCOPE}" \
    --arg idx "${INDEX}" \
    --arg notify "${NOTIFY}" '{
    name: "[Azure Logs] ログの取り込み量が急増しています",
    type: "log alert",

    query: "logs(\"\($scope)\").index(\"\($idx)\").rollup(\"count\").last(\"15m\") > 1000",

    message: (
      "{{#is_alert}}\n" +
      "15 分間に {{value}} 件のログが届いています。想定を超えています。\n\n" +
      "⚠ ログは取り込み量 (GB) とインデックスのイベント件数で課金されます。\n" +
      "   放置すると請求が跳ねます。\n\n" +
      "止める手段を効果の大きい順に:\n" +
      "  1. Azure 側の診断設定を外す / タグフィルタを絞る (取り込みが止まる)\n" +
      "  2. 不要なログカテゴリを無効にする\n" +
      "  3. Datadog の除外フィルタ (インデックスだけ止まる。取り込み課金は続く)\n" +
      "  4. インデックスの日次上限 (保険)\n\n" +
      "詳細: docs/06-lab4-monitor-cost.md の手順 5\n" +
      "{{/is_alert}}\n\n" +
      "{{#is_recovery}}\nログ量が想定内に戻りました。\n{{/is_recovery}}\n\n" +
      $notify
    ),

    tags: ["source:azure", "env:study", "managed_by:curl", "signal:logs", "purpose:cost-guard"],

    options: {
      thresholds: { critical: 1000, warning: 500 },
      enable_logs_sample: false,
      notify_no_data: false,
      new_group_delay: 300,
      renotify_interval: 0,
      include_tags: true
    }
  }')"
  ;;

*)
  die "使い方: $0 {denied|webapp-errors|volume}"
  ;;
esac

echo "=== 送信するリクエストボディ ==="
echo "${PAYLOAD}" | jq .
echo

read -r -p "このモニターを作成しますか? [y/N] " answer || answer=""
[[ "${answer}" == "y" || "${answer}" == "Y" ]] || die "中止しました。"

RESULT="$(dd_api POST /api/v1/monitor "${PAYLOAD}")"
echo "${RESULT}" | jq '{id, name, type, query, overall_state}'

MONITOR_ID="$(echo "${RESULT}" | jq -r '.id')"

cat <<EOT

✅ モニターを作成しました (id: ${MONITOR_ID})。

  画面で確認:
    https://app.${DD_SITE}/monitors/${MONITOR_ID}

  ⚠ 作成直後は "No Data" 表示になります。
    評価ウィンドウ (15 分) の分のログが溜まるまで待ってください。

  わざと鳴らしてみる:
    ./scripts/gen-keyvault-audit.sh denied 10
    → 401 / 403 を量産して閾値 (5 件) を超えさせる
    → 数分後に ALERT に変わる
    → 放置すれば自動で OK に戻る

  第 8 章で削除してください:
    curl -sS -X DELETE "https://api.${DD_SITE}/api/v1/monitor/${MONITOR_ID}" \\
      -H "DD-API-KEY: \${DD_API_KEY}" -H "DD-APPLICATION-KEY: \${DD_APP_KEY}"

EOT
