#!/usr/bin/env bash
#
# ログが本当に Datadog に届いているかを CLI で確認する。
#
#   POST /api/v2/logs/events/search
#   POST /api/v2/logs/analytics/aggregate   (count モード)
#
# GUI の Log Explorer と同じことを API でやるだけですが、
# 「画面の操作に自信がない」段階の答え合わせに便利です。
# Lab 1 / Lab 2 / 第 7 章のトラブルシュートで使います。
#
# ⚠ このスクリプトは「インデックスされたログ」しか見えません。
#    除外フィルタ (Lab 4) で落としたログは API 検索では出てきません。
#    Live Tail には出るのに検索で出ない場合は除外を疑ってください。
#
# 使い方:
#   source scripts/00-env.sh
#   ./scripts/dd-search-logs.sh                       # recent と同じ
#   ./scripts/dd-search-logs.sh recent                # この Lab のログを直近 15 分
#   ./scripts/dd-search-logs.sh detail                # 最新 1 件の全属性を見る
#   ./scripts/dd-search-logs.sh recent 60             # 直近 60 分
#   ./scripts/dd-search-logs.sh query 'source:til-lab'
#   ./scripts/dd-search-logs.sh query '@resultType:Failure' 60
#   ./scripts/dd-search-logs.sh count 'source:til-lab' 60 @operationName
#   ./scripts/dd-search-logs.sh wait                  # 届くまでポーリング (Lab 2)

source "$(dirname "$0")/_common.sh"

require_cmd curl jq
require_dd_env

MODE="${1:-recent}"

# 検索結果を人間が読める 1 行にまとめる。
#
# ログは属性が多すぎて生の JSON は読めないので、
# 「いつ / どの status / どの service / 本文の先頭」だけを出す。
print_results() {
  # Azure の診断ログは message (本文) が空で届き、中身は属性に入る。
  # 本文が空のときは、属性から読める形を組み立てる。
  #   <操作名> (<結果>)  on <リソース名>  from <呼び出し元 IP>
  # callerIpAddress を出すのは、PII マスキング (Lab 2 手順 8) の
  # 確認をこの一覧だけでできるようにするため。
  jq -r '
    if (.data | length) == 0 then
      "  (該当なし)"
    else
      .data[]
      | .attributes as $a
      | ($a.attributes // {}) as $x
      | (
          if (($a.message // "") | tostring | length) > 0 then
            ($a.message | tostring | gsub("\n"; " "))
          elif ($x.operationName // null) != null then
            ($x.operationName | tostring)
            + (if $x.resultType then " (" + ($x.resultType | tostring) + ")" else "" end)
            + (if $x.resource_name then "  on " + ($x.resource_name | tostring) else "" end)
            + (if $x.callerIpAddress then "  from " + ($x.callerIpAddress | tostring) else "" end)
          else
            "(本文なし)"
          end
        ) as $body
      | "  "
        + ($a.timestamp // "-")
        + "  [" + (($a.status // "-") | ascii_upcase) + "]"
        + "  " + ($a.service // "-")
        + "  " + ($body | .[0:120])
    end
  '
}

do_search() {
  local query="$1" minutes="$2" limit="${3:-25}"
  local from payload
  from="$(iso8601_ago "${minutes}")"

  payload="$(jq -n \
    --arg q "${query}" \
    --arg f "${from}" \
    --argjson l "${limit}" '{
      filter: { query: $q, from: $f, to: "now" },
      sort: "-timestamp",
      page: { limit: $l }
    }')"

  echo "=== 検索条件 ==="
  echo "  クエリ   : ${query}"
  echo "  期間     : ${from} 〜 now (直近 ${minutes} 分)"
  echo

  local result
  result="$(dd_api POST /api/v2/logs/events/search "${payload}")"

  echo "=== 結果 (新しい順・最大 ${limit} 件) ==="
  echo "${result}" | print_results
  echo
  echo "  件数: $(echo "${result}" | jq '.data | length')"
}

case "${MODE}" in
detail)
  # ログ 1 件の全属性を出す。
  #
  # Azure のログは message が空で、中身がすべて属性に入る。
  # 一覧表示では見えない値 (callerIpAddress / properties の中身など) を
  # 確認したいときに使う。Lab 3 で属性のパスを調べるのにも使う。
  QUERY="${2:-$(log_scope)}"
  MIN="${3:-15}"
  FROM="$(iso8601_ago "${MIN}")"

  # stdout は純粋な JSON だけにして、jq にそのまま渡せるようにする。
  # 説明は stderr へ。さらに、パイプしているとき ([ -t 1 ] が偽) は
  # 説明そのものを出さない。答えが埋もれて読みにくくなるため。
  if [ -t 1 ]; then
    echo "=== 最新 1 件の中身 (クエリ: ${QUERY} / 直近 ${MIN} 分) ===" >&2
  fi

  dd_api POST /api/v2/logs/events/search \
    "$(jq -n --arg q "${QUERY}" --arg f "${FROM}" '{
        filter: { query: $q, from: $f, to: "now" },
        sort: "-timestamp",
        page: { limit: 1 }
      }')" \
    | jq 'if (.data | length) == 0 then "(該当なし)" else
            .data[0].attributes
            | { timestamp, status, service, host, message,
                tags: (.tags // []),
                attributes: (.attributes // {}) }
          end'

  # 使い方の案内も、パイプしていないときだけ出す
  if [ -t 1 ]; then
    cat >&2 <<'EOT'

ℹ 属性を絞って見る

  ./scripts/dd-search-logs.sh detail | jq '.attributes.callerIpAddress'
  ./scripts/dd-search-logs.sh detail | jq '.attributes | keys'

EOT
  fi
  exit 0
  ;;
recent)
  MIN="${2:-15}"
  SCOPE="$(log_scope)"
  echo "ℹ この Lab のログを探します (スコープ: ${SCOPE})"
  echo
  do_search "${SCOPE}" "${MIN}"
  ;;

query)
  [[ -n "${2:-}" ]] || die "使い方: $0 query '<検索クエリ>' [分]"
  do_search "$2" "${3:-15}"
  ;;

count)
  # 件数の内訳を出す。「どの操作が多いのか」= どこに取り込み量を
  # 使っているのかを知るのが目的で、Lab 4 のコスト章で使う。
  QUERY="${2:-*}"
  MIN="${3:-60}"
  GROUP="${4:-@operationName}"
  FROM="$(iso8601_ago "${MIN}")"

  PAYLOAD="$(jq -n \
    --arg q "${QUERY}" \
    --arg f "${FROM}" \
    --arg g "${GROUP}" '{
      filter: { query: $q, from: $f, to: "now" },
      compute: [ { aggregation: "count", type: "total" } ],
      group_by: [ { facet: $g, limit: 20, sort: { aggregation: "count", order: "desc" } } ]
    }')"

  echo "=== 件数の内訳 ==="
  echo "  クエリ   : ${QUERY}"
  echo "  期間     : 直近 ${MIN} 分"
  echo "  グループ : ${GROUP}"
  echo

  dd_api POST /api/v2/logs/analytics/aggregate "${PAYLOAD}" \
    | jq -r '
        if (.data.buckets // [] | length) == 0 then
          "  (該当なし / ファセットが未定義の可能性があります)"
        else
          .data.buckets[]
          | "  " + ((.by | to_entries | map(.value) | join(",")) // "-")
            + "  : " + (.computes.c0 // .computes | tostring) + " 件"
        end
      '

  cat <<'EOT'

ℹ 「(該当なし / ファセットが未定義の可能性があります)」と出た場合:

   集計にはファセットが必要です。@operationName のような属性は、
   ファセットとして定義されていないと group_by に使えません。
   ファセットを作るのは Lab 3 の手順 5 です。

EOT
  ;;

wait)
  # Lab 2 用。診断設定を付けた直後は時間がかかるので、
  # 届くまで一定間隔でポーリングする。
  #
  # ⚠ 公式は「診断設定を付けてからデータが流れ始めるまで最大 90 分」
  #    「24 時間出なければ異常」としている。
  #    初回は本当に待つ必要があるので、焦って設定を壊さないこと。
  QUERY="${2:-$(log_scope)}"
  MAX_TRIES="${3:-30}"
  INTERVAL=60

  echo "ℹ ログが届くまでポーリングします。"
  echo "  クエリ   : ${QUERY}"
  echo "  間隔     : ${INTERVAL} 秒 x 最大 ${MAX_TRIES} 回 ($((MAX_TRIES * INTERVAL / 60)) 分)"
  echo
  echo "  ⚠ 診断設定の初動は公式で最大 90 分です。"
  echo "    ここで見つからなくても、まだ異常とは言えません。"
  echo

  FROM="$(iso8601_ago 180)"
  i=1
  while [[ "${i}" -le "${MAX_TRIES}" ]]; do
    PAYLOAD="$(jq -n --arg q "${QUERY}" --arg f "${FROM}" '{
        filter: { query: $q, from: $f, to: "now" },
        sort: "-timestamp",
        page: { limit: 5 }
      }')"

    COUNT="$(dd_api POST /api/v2/logs/events/search "${PAYLOAD}" | jq '.data | length')"

    if [[ "${COUNT}" -gt 0 ]]; then
      printf '\r  %3d / %3d  → %s 件 見つかりました\n\n' "${i}" "${MAX_TRIES}" "${COUNT}"
      do_search "${QUERY}" 180 10
      exit 0
    fi

    printf '\r  %3d / %3d  まだ届いていません' "${i}" "${MAX_TRIES}"
    i=$((i + 1))
    [[ "${i}" -le "${MAX_TRIES}" ]] && sleep "${INTERVAL}"
  done

  printf '\n\n'
  die "$((MAX_TRIES * INTERVAL / 60)) 分待ちましたが届きませんでした。docs/07-troubleshooting.md の切り分け手順に進んでください。"
  ;;

*)
  die "使い方: $0 {recent [分]|detail [クエリ] [分]|query <クエリ> [分]|count <クエリ> [分] [ファセット]|wait [クエリ] [回数]}"
  ;;
esac

cat <<EOT

ℹ GUI で同じことを見る:
    https://app.${DD_SITE}/logs

EOT
