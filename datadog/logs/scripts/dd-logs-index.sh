#!/usr/bin/env bash
#
# Lab 4 / 手順 6: ログインデックスの除外フィルタ・保持期間・日次上限を操作する。
#
#   GET /api/v1/logs/config/indexes
#   GET /api/v1/logs/config/indexes/{name}
#   PUT /api/v1/logs/config/indexes/{name}
#
# ⚠ インデックス API は v1 です。v2 には存在しません。
#
# ⚠ PUT は設定を「置き換える」API です。
#    そのためこのスクリプトは必ず GET → jq で加工 → PUT の順で動き、
#    変えたい項目以外は現在値をそのまま送り返します。
#    手で PUT を組むと、省略した項目が既定値に戻って事故ります。
#    (メトリクス教材の dd-azure-scope.sh と同じ注意です)
#
# ⚠ もっと重要な注意: 除外フィルタは「インデックスしない」設定であって
#    「取り込まない」設定ではありません。
#
#      取り込み (Ingest) の課金 : 発生する
#      インデックスの課金        : 発生しない
#      Live Tail                : 出る
#      検索・ログモニター        : 出ない / 鳴らない
#
#    本当に量を減らしたいなら Azure 側の診断設定とタグフィルタを見直します。
#    優先順位は docs/06-lab4-monitor-cost.md の手順 5 を参照。
#
# 使い方:
#   source scripts/00-env.sh
#   ./scripts/dd-logs-index.sh list                      # インデックス名の一覧
#   ./scripts/dd-logs-index.sh show
#   ./scripts/dd-logs-index.sh backup > /tmp/idx.json     # 第 8 章で戻すため必須
#   ./scripts/dd-logs-index.sh exclude-add 'noisy-vaultget' '@operationName:VaultGet' 90
#   ./scripts/dd-logs-index.sh exclude-toggle 'noisy-vaultget' off
#   ./scripts/dd-logs-index.sh exclude-remove 'noisy-vaultget'
#   ./scripts/dd-logs-index.sh retention 3
#   ./scripts/dd-logs-index.sh daily-limit 1000000
#   ./scripts/dd-logs-index.sh restore /tmp/idx.json

source "$(dirname "$0")/_common.sh"

require_cmd curl jq
require_dd_env

INDEX="${DD_LOGS_INDEX:-main}"
MODE="${1:-show}"

get_index() {
  dd_api GET "/api/v1/logs/config/indexes/${INDEX}"
}

# read-modify-write の肝。
# 現在値を取得し、jq のフィルタを 1 つ適用して、全体を送り返す。
put_index() {
  local payload="$1"
  echo "=== 送信するリクエストボディ ==="
  echo "${payload}" | jq .
  echo
  echo "⚠ PUT は置き換えです。上の内容がインデックス設定の全体になります。"
  echo
  read -r -p "この内容で更新しますか? [y/N] " answer || answer=""
  [[ "${answer}" == "y" || "${answer}" == "Y" ]] || die "中止しました。"

  dd_api PUT "/api/v1/logs/config/indexes/${INDEX}" "${payload}" | jq .
}

case "${MODE}" in
list)
  # インデックス名が分からないときに最初に叩く。
  #
  # この教材は DD_LOGS_INDEX=main を既定にしているが、
  # 組織によって名前が違うことがある。まずここで実際の名前を確認する。
  echo "=== この組織のログインデックス一覧 ==="
  echo

  dd_api GET /api/v1/logs/config/indexes \
    | jq -r '
        if ((.indexes // []) | length) == 0 then
          "  (インデックスがありません)"
        else
          (.indexes // [])[]
          | "  " + .name
            + "   保持 " + ((.num_retention_days // "-") | tostring) + " 日"
            + (if .daily_limit then "   日次上限 " + (.daily_limit | tostring) else "" end)
        end
      '

  cat <<EOT

ℹ 使いたいインデックスが '${INDEX}' と違う場合は、
  scripts/00-env.sh の DD_LOGS_INDEX をその名前に変えてください。

  一覧が空の場合、まだログを 1 件も送っていない可能性があります。
  Lab 1 の ./scripts/dd-send-log.sh simple を先に実行してください。

EOT
  exit 0
  ;;
show)
  echo "=== インデックス '${INDEX}' の現在の設定 ==="
  echo

  CUR="$(get_index)"

  echo "${CUR}" | jq -r '
    "  名前               : " + (.name // "-")
    + "\n  保持期間           : " + ((.num_retention_days // "-") | tostring) + " 日"
    + "\n  日次上限           : " + (if .daily_limit then (.daily_limit | tostring) + " イベント" else "(未設定)" end)
    + "\n  上限到達時に破棄   : " + (if .is_rate_limited then "はい" else "いいえ" end)
    + "\n  フィルタ (何を入れるか): " + ((.filter.query // "(すべて)") | if . == "" then "(すべて)" else . end)
  '
  echo
  echo "--- 除外フィルタ (何をインデックスから落とすか) ---"
  echo

  echo "${CUR}" | jq -r '
    if ((.exclusion_filters // []) | length) == 0 then
      "  (なし)"
    else
      (.exclusion_filters // [])[]
      | "  " + (if .is_enabled then "有効" else "無効" end)
        + "  サンプリング " + (((.filter.sample_rate // 0) * 100) | floor | tostring) + "%"
        + "  " + (.name // "(名前なし)")
        + "\n      query: " + ((.filter.query // "(なし)"))
    end
  '

  cat <<'EOT'

ℹ サンプリング率の読み方に注意。

   Datadog の sample_rate は「落とす割合」ではなく
   「インデックスから除外する割合」です。

     sample_rate = 1.0  → 一致したログを 100% 除外する (全部捨てる)
     sample_rate = 0.9  → 90% 除外し、10% だけインデックスする
     sample_rate = 0    → 除外しない

   「全部は捨てたくないが量は減らしたい」ときに 0.9 などを使います。

   ⚠ 第 8 章で元に戻せるよう、今の設定を保存しておいてください:
       ./scripts/dd-logs-index.sh backup > /tmp/idx.json

EOT
  ;;

backup)
  # 標準出力に生の JSON を出すだけ。リダイレクトして保存する。
  # 画面を汚さないよう、説明は stderr に出す。
  echo "ℹ インデックス '${INDEX}' の現在値を出力します。ファイルにリダイレクトしてください。" >&2
  get_index | jq .
  ;;

exclude-add)
  NAME="${2:-}"
  QUERY="${3:-}"
  PERCENT="${4:-100}"
  [[ -n "${NAME}" && -n "${QUERY}" ]] || die "使い方: $0 exclude-add '<名前>' '<クエリ>' [除外する割合 0-100]"
  [[ "${PERCENT}" =~ ^[0-9]+$ ]] && [[ "${PERCENT}" -le 100 ]] || die "割合は 0〜100 の数値で指定してください。"

  echo "ℹ 除外フィルタを追加します。"
  echo "    名前       : ${NAME}"
  echo "    クエリ     : ${QUERY}"
  echo "    除外する割合: ${PERCENT}% (残り $((100 - PERCENT))% はインデックスされる)"
  echo

  PAYLOAD="$(get_index | jq \
    --arg n "${NAME}" \
    --arg q "${QUERY}" \
    --argjson r "$(awk -v p="${PERCENT}" 'BEGIN { printf "%.4f", p / 100 }')" '
      {
        filter: .filter,
        num_retention_days: .num_retention_days,
        daily_limit: .daily_limit,
        exclusion_filters: ((.exclusion_filters // []) + [{
          name: $n,
          is_enabled: true,
          filter: { query: $q, sample_rate: $r }
        }])
      }
      | with_entries(select(.value != null))
    ')"

  put_index "${PAYLOAD}"
  ;;

exclude-toggle)
  NAME="${2:-}"
  STATE="${3:-}"
  [[ -n "${NAME}" ]] || die "使い方: $0 exclude-toggle '<名前>' {on|off}"
  case "${STATE}" in
  on) ENABLED="true" ;;
  off) ENABLED="false" ;;
  *) die "使い方: $0 exclude-toggle '<名前>' {on|off}" ;;
  esac

  PAYLOAD="$(get_index | jq \
    --arg n "${NAME}" \
    --argjson e "${ENABLED}" '
      {
        filter: .filter,
        num_retention_days: .num_retention_days,
        daily_limit: .daily_limit,
        exclusion_filters: ((.exclusion_filters // [])
          | map(if .name == $n then .is_enabled = $e else . end))
      }
      | with_entries(select(.value != null))
    ')"

  put_index "${PAYLOAD}"
  ;;

exclude-remove)
  NAME="${2:-}"
  [[ -n "${NAME}" ]] || die "使い方: $0 exclude-remove '<名前>'"

  PAYLOAD="$(get_index | jq --arg n "${NAME}" '
      {
        filter: .filter,
        num_retention_days: .num_retention_days,
        daily_limit: .daily_limit,
        exclusion_filters: ((.exclusion_filters // []) | map(select(.name != $n)))
      }
      | with_entries(select(.value != null))
    ')"

  put_index "${PAYLOAD}"
  ;;

retention)
  DAYS="${2:-}"
  [[ "${DAYS}" =~ ^[0-9]+$ ]] || die "使い方: $0 retention <日数>"

  cat <<EOT
ℹ 保持期間を ${DAYS} 日に変更します。

  ⚠ 保持期間はインデックスの課金軸に直接効きます。
    課金は「イベント件数 x 保持期間」なので、15 日から 3 日にすれば
    インデックスの課金は約 1/5 になります。

  ⚠ ただし取り込み (Ingest) の課金は変わりません。
    そちらは Azure 側の診断設定を見直さないと減りません。

  ⚠ 選べる日数は契約プランによって決まっています (3 / 7 / 15 / 30 日など)。
    対応していない値を送るとエラーになります。

EOT

  PAYLOAD="$(get_index | jq --argjson d "${DAYS}" '
      {
        filter: .filter,
        num_retention_days: $d,
        daily_limit: .daily_limit,
        exclusion_filters: (.exclusion_filters // [])
      }
      | with_entries(select(.value != null))
    ')"

  put_index "${PAYLOAD}"
  ;;

daily-limit)
  LIMIT="${2:-}"
  [[ "${LIMIT}" =~ ^[0-9]+$ ]] || die "使い方: $0 daily-limit <イベント数>"

  cat <<EOT
ℹ 日次のインデックス上限を ${LIMIT} イベントに設定します。

  ⚠ これは「保険」です。上限に達すると、その日の残りは
    インデックスされなくなります (取り込みは続くので Ingest 課金は発生します)。

    暴走を止める効果はありますが、同時に「その日の監視が止まる」ことになります。
    本番では上限そのものにアラートを設定しておくのが定石です。

EOT

  PAYLOAD="$(get_index | jq --argjson l "${LIMIT}" '
      {
        filter: .filter,
        num_retention_days: .num_retention_days,
        daily_limit: $l,
        exclusion_filters: (.exclusion_filters // [])
      }
      | with_entries(select(.value != null))
    ')"

  put_index "${PAYLOAD}"
  ;;

restore)
  FILE="${2:-}"
  [[ -n "${FILE}" && -f "${FILE}" ]] || die "使い方: $0 restore <backup で保存した JSON ファイル>"

  echo "ℹ ${FILE} の内容でインデックス設定を復元します。"
  echo

  PAYLOAD="$(jq '
      {
        filter: .filter,
        num_retention_days: .num_retention_days,
        daily_limit: .daily_limit,
        exclusion_filters: (.exclusion_filters // [])
      }
      | with_entries(select(.value != null))
    ' "${FILE}")"

  put_index "${PAYLOAD}"
  ;;

*)
  die "使い方: $0 {list|show|backup|exclude-add|exclude-toggle|exclude-remove|retention|daily-limit|restore}"
  ;;
esac

cat <<EOT

✅ 完了しました。現在値を確認してください:
     ./scripts/dd-logs-index.sh show

  GUI では Logs → Configuration → Indexes で同じものが見えます:
     https://app.${DD_SITE}/logs/pipelines/indexes

EOT
