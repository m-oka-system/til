#!/usr/bin/env bash
#
# Lab 3 / 手順 1: ログパイプラインとプロセッサの中身を読む。
#
#   GET /api/v1/logs/config/pipelines
#   GET /api/v1/logs/config/pipeline-order
#
# ⚠ パイプライン API は v1 です。v2 にはありません。
#    (ログ関連 API は v1 と v2 が混在しています。99-reference.md の一覧を参照)
#
# GUI の Logs → Configuration → Pipelines と同じ内容です。
# UI だとクリックして開かないと中が見えないので、
# 「どの source にどのプロセッサが何個当たっているか」は CLI の方が見やすいです。
#
# ---- このスクリプトで理解したいこと ----
#
# Azure のログが「それっぽい形」で届くのは、転送の仕組みのおかげではなく
# Datadog 側の integration pipeline が整形しているからです。
#
# そして重要な性質がひとつ:
#   パイプラインは取り込み時に 1 回だけ走ります。
#   後からプロセッサを直しても、すでに届いたログは直りません。
#
# 使い方:
#   source scripts/00-env.sh
#   ./scripts/dd-pipeline-show.sh                  # 一覧 (概要)
#   ./scripts/dd-pipeline-show.sh azure            # 名前に azure を含むものを詳細表示
#   ./scripts/dd-pipeline-show.sh detail <id>      # 1 本のプロセッサを全部出す
#   ./scripts/dd-pipeline-show.sh order            # 実行順

source "$(dirname "$0")/_common.sh"

require_cmd curl jq
require_dd_env

MODE="${1:-list}"

case "${MODE}" in
list)
  echo "=== パイプライン一覧 ==="
  echo
  echo "  実行順に並んでいます。上から順に filter に一致するログを処理します。"
  echo

  dd_api GET /api/v1/logs/config/pipelines \
    | jq -r '
        .[]
        | "  " + (if .is_enabled then "有効" else "無効" end)
          + "  " + (if .is_read_only then "既製" else "自作" end)
          + "  プロセッサ " + ((.processors // []) | length | tostring) + " 個"
          + "  " + .name
          + "\n      filter : " + ((.filter.query // "(なし)"))
          + "\n      id     : " + .id
      '

  cat <<'EOT'

ℹ 「既製」は Datadog が用意した integration pipeline です。
   読み取り専用なので直接は編集できません。
   足りない処理は「自作」のパイプラインを後ろに足して補います。

   次にやること:
     ./scripts/dd-pipeline-show.sh azure     # Azure 用のものを詳しく見る

EOT
  ;;

azure)
  echo "=== 名前に azure を含むパイプライン ==="
  echo

  RESULT="$(dd_api GET /api/v1/logs/config/pipelines)"
  MATCHED="$(echo "${RESULT}" | jq '[.[] | select(.name | ascii_downcase | test("azure"))]')"

  if [[ "$(echo "${MATCHED}" | jq 'length')" -eq 0 ]]; then
    cat <<'EOT'
  (見つかりません)

  integration pipeline は「そのソースのログが初めて届いたとき」に
  自動で追加されます。まだ Azure のログが 1 件も届いていない場合、
  パイプラインは存在しません。

  Lab 2 を完了してから再実行してください。
EOT
    exit 0
  fi

  echo "${MATCHED}" | jq -r '
    .[]
    | "■ " + .name
      + "\n  id     : " + .id
      + "\n  filter : " + ((.filter.query // "(なし)"))
      + "\n  有効   : " + (if .is_enabled then "はい" else "いいえ" end)
      + "\n  プロセッサ (" + ((.processors // []) | length | tostring) + " 個):"
      + "\n"
      + ((.processors // [])
         | to_entries
         | map(
             "    " + ((.key + 1) | tostring) + ". [" + (.value.type // "?") + "] "
             + (.value.name // "(名前なし)")
             + (if .value.sources then "\n         入力: " + (.value.sources | join(", ")) else "" end)
             + (if .value.target then "\n         出力: " + .value.target else "" end)
           )
         | join("\n"))
  '

  cat <<'EOT'

ℹ プロセッサの type でやっていることが分かります。

   grok-parser        文字列を正規表現のように分解して属性にする
   attribute-remapper 属性を別の名前に移す (ネストを剥がすのに使う)
   status-remapper    指定した属性の値から status (色) を決める
   service-remapper   指定した属性の値から service を決める
   date-remapper      指定した属性を timestamp として使う
   message-remapper   指定した属性を本文 (message) として使う
   category-processor  条件に応じて分類用の属性を足す

   次にやること:
     ./scripts/dd-pipeline-show.sh detail <id>   # 全フィールドを生で見る

EOT
  ;;

detail)
  [[ -n "${2:-}" ]] || die "使い方: $0 detail <pipeline_id>"
  echo "=== パイプラインの生 JSON ==="
  echo
  dd_api GET "/api/v1/logs/config/pipelines/$2" | jq .
  ;;

order)
  echo "=== パイプラインの実行順 ==="
  echo
  echo "  ⚠ 順序が意味を持ちます。"
  echo "    自作パイプラインを integration pipeline の「前」に置くと、"
  echo "    既製のプロセッサが期待する属性がまだ無い状態で走ってしまい、"
  echo "    整形が噛み合いません。原則として「後ろ」に置きます。"
  echo

  ORDER="$(dd_api GET /api/v1/logs/config/pipeline-order)"
  NAMES="$(dd_api GET /api/v1/logs/config/pipelines)"

  echo "${ORDER}" | jq -r '.pipeline_ids[]' | while read -r pid; do
    nm="$(echo "${NAMES}" | jq -r --arg p "${pid}" '.[] | select(.id == $p) | .name')"
    ro="$(echo "${NAMES}" | jq -r --arg p "${pid}" '.[] | select(.id == $p) | if .is_read_only then "既製" else "自作" end')"
    printf '  %-6s %s\n' "${ro}" "${nm:-${pid}}"
  done

  cat <<'EOT'

ℹ 順序を変えるには GUI の Logs → Pipelines でドラッグするか、
   PUT /api/v1/logs/config/pipeline-order を使います。

EOT
  ;;

*)
  die "使い方: $0 {list|azure|detail <id>|order}"
  ;;
esac
