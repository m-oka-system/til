#!/usr/bin/env bash
#
# Lab 3 / 手順 6: Web App に HTTP リクエストを送って
# AppServiceHTTPLogs を発生させる。
#
# ⚠ 先に lab3-webapp.tf を有効化しておく必要があります。
#     cd terraform && mv lab3-webapp.tf.disabled lab3-webapp.tf && terraform apply
#
# アプリコードはデプロイしていないので Azure の既定ページが返りますが、
# HTTP ログ (CsMethod / CsUriStem / ScStatus / TimeTaken / UserAgent) は
# それでもきちんと記録されます。
#
# 存在しないパスを叩けばエラー系のステータスも作れるので、
# 「ステータスコードの違うログ」を 1 本のスクリプトで用意できます。
#
# ---- なぜ 2 種類目のログが必要なのか ----
#
# Key Vault の AuditEvent は Azure リソースログの共通スキーマに素直に従った
# 「監査ログ」型でした。AppServiceHTTPLogs は「アクセスログ」型で、
# 中身のフィールド名が完全に違います。
#
# この 2 つを同じ言葉 (http.method / http.status_code など) で検索できるように
# 揃えるのがパイプラインの仕事で、それが Lab 3 の目的です。
#
# ⚠ 本番の Web App に同じ診断設定を付けると量が跳ねます。
#    100 req/s のサイトなら 1 KB x 100 x 86,400 ≒ 8.6 GB/日 です。
#    「リクエスト数に比例する」のが HTTP ログの怖さです。
#
# 使い方:
#   ./scripts/gen-webapp-logs.sh            # 既定 30 リクエスト
#   ./scripts/gen-webapp-logs.sh 100

source "$(dirname "$0")/_common.sh"

require_cmd curl terraform

URL="$(tf_out web_app_url)"
TOTAL="${1:-30}"

[[ "${TOTAL}" =~ ^[0-9]+$ ]] || die "リクエスト数は数値で指定してください。"

cat <<EOT
=== Web App に HTTP リクエストを送ります ===

  URL        : ${URL}
  リクエスト : ${TOTAL}

  内訳 (ステータスコードを散らすため 3 種類を順番に叩きます):
    GET /                      -> 200 (既定ページ)
    GET /no-such-page-xxxx     -> 404
    GET /?lab=logs&n=<連番>     -> 200 (クエリ文字列あり。CsUriQuery が入る)

EOT

# bash 3.2 (macOS 標準) でも動くよう連想配列は使わない
ok=0
notfound=0
other=0

i=1
while [[ "${i}" -le "${TOTAL}" ]]; do
  case $((i % 3)) in
  1) path="/" ;;
  2) path="/no-such-page-${i}" ;;
  0) path="/?lab=logs&n=${i}" ;;
  esac

  # -o /dev/null で本文は捨て、ステータスコードだけ取る。
  # --max-time を付けておかないと、F1 プランのコールドスタートで
  # 最初の 1 発が長時間ぶら下がることがある。
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "${URL%/}${path}" || echo "000")"

  case "${code}" in
  200 | 201 | 204) ok=$((ok + 1)) ;;
  404) notfound=$((notfound + 1)) ;;
  *) other=$((other + 1)) ;;
  esac

  printf '\r  %3d / %3d  (200 系 %d / 404 %d / その他 %d)' \
    "${i}" "${TOTAL}" "${ok}" "${notfound}" "${other}"
  i=$((i + 1))
done
printf '\n'

cat <<EOT

✅ ${TOTAL} 件のリクエストを送りました。
   200 系 ${ok} / 404 ${notfound} / その他 ${other}
   概算の取り込み量: $((TOTAL)) KB 前後 (1 レコード 1 KB として)

  ⚠ 「その他」が多い場合:
    F1 (Free) プランには 1 日あたりの CPU 時間の上限があります。
    上限に達すると 403 が返るようになります。
    その場合は翌日まで待つか、リクエスト数を減らしてください。

  次にやること:
    1. 2〜5 分待つ (診断設定を付けた直後なら最大 90 分)
    2. ./scripts/dd-search-logs.sh query '@http.status_code:404' 60
       ただし属性名はパイプライン適用後の形に依存します。
       まずは素のフリーテキストで探すのが確実です:
         ./scripts/dd-search-logs.sh query '$(basename "${URL}")' 60
    3. Key Vault の AuditEvent と並べて、フィールド名が
       どれだけ違うかを見比べる (docs/05-lab3-pipeline.md 手順 6)

EOT
