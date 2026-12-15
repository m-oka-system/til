#!/usr/bin/env bash
#
# Lab 1 / 手順 2・4・5・6・7: HTTP Logs Intake にログを送る。
#
#   POST https://http-intake.logs.${DD_SITE}/api/v2/logs
#
# Azure リソースは一切使いません。課金もゼロです。
# 必要なのは API キーだけで、アプリケーションキーは要りません。
#
# 成功すると HTTP 202 と空のボディ `{}` が返ります。
# 「200 ではなく 202」なのは、Datadog が受け取っただけで
# まだインデックスしていないことを表しています。
#
# 使い方:
#   source scripts/00-env.sh
#   ./scripts/dd-send-log.sh                 # simple と同じ
#   ./scripts/dd-send-log.sh simple          # 手順 2: 最小のログを 1 本
#   ./scripts/dd-send-log.sh attrs           # 手順 4: 予約属性を振って 6 本
#   ./scripts/dd-send-log.sh broken          # 手順 5: わざと間違えて 4 本
#   ./scripts/dd-send-log.sh azure           # 手順 6: Azure 形式の JSON を 1 本
#   ./scripts/dd-send-log.sh gzip            # 手順 7: gzip 圧縮して送る
#   ./scripts/dd-send-log.sh raw '[{"message":"hi","ddsource":"til-lab"}]'

source "$(dirname "$0")/_common.sh"

require_cmd curl jq
require_dd_api_key

MODE="${1:-simple}"

# この Lab のログだけを後から探せるようにする目印。
# Log Explorer では `source:til-lab` で絞り込める。
SRC="til-lab"
HOST="$(hostname -s 2>/dev/null || echo localhost)"

show_and_send() {
  local label="$1" body="$2" gzip_mode="${3:-}"
  echo "=== ${label} ==="
  echo "${body}" | jq .
  echo
  echo "--- レスポンス ---"
  dd_logs_post "${body}" "${gzip_mode}"
  echo
}

case "${MODE}" in
simple)
  # 最小のログ。message だけでも通る。
  # ただし status も service も付けていないので、
  # Log Explorer では既定値の info (青) として表示される。
  BODY="$(jq -n --arg s "${SRC}" --arg h "${HOST}" '[
    {
      ddsource: $s,
      hostname: $h,
      service: "lab1-manual",
      message: "はじめての手送りログ。Azure はまだ登場していない。"
    }
  ]')"
  show_and_send "最小のログを 1 本" "${BODY}"
  ;;

attrs)
  # 予約属性を 1 つずつ変えて、UI の見え方の違いを観察するための 6 本。
  #
  # 予約属性は host / source / status / service / trace_id / message の 6 つ。
  # 送信時のキー名が異なるものがあるので注意:
  #   source  -> ddsource
  #   host    -> hostname
  #   tags    -> ddtags  (カンマ区切りの key:value)
  BODY="$(jq -n --arg s "${SRC}" --arg h "${HOST}" '[
    {
      ddsource: $s, hostname: $h, service: "lab1-status",
      status: "info",
      message: "status=info のログ。Log Explorer では青で表示される。"
    },
    {
      ddsource: $s, hostname: $h, service: "lab1-status",
      status: "warn",
      message: "status=warn のログ。オレンジで表示される。"
    },
    {
      ddsource: $s, hostname: $h, service: "lab1-status",
      status: "error",
      message: "status=error のログ。赤で表示され、Error Tracking の対象になる。"
    },
    {
      ddsource: $s, hostname: "pretend-vm-01", service: "lab1-host",
      status: "info",
      message: "hostname を変えたログ。Host 欄が pretend-vm-01 になる。"
    },
    {
      ddsource: $s, hostname: $h, service: "lab1-another-service",
      status: "info",
      message: "service を変えたログ。Service 一覧に別項目として現れる。"
    },
    {
      ddsource: $s, hostname: $h, service: "lab1-tags",
      status: "info",
      ddtags: "env:study,team:platform,lab:logs-1",
      message: "ddtags を付けたログ。env:study で絞り込めるようになる。"
    }
  ]')"
  show_and_send "予約属性を振った 6 本" "${BODY}"
  ;;

broken)
  # わざと「間違った形」を送る 4 本。
  #
  # 失敗の形を先に見ておくと、Lab 2 で本物の Azure ログが
  # 思った形で入らなかったときに原因を切り分けられる。
  #
  # ⚠ status の解釈は「先頭文字の前方一致 (大文字小文字を区別しない)」である。
  #    err→error / w→warning / i→info / c→critical / f→emerg /
  #    o または s→OK / それ以外→info
  #    つまり "ERR" は正しく error になる。間違った値でも何かにマッピングされる。
  BODY="$(jq -n --arg s "${SRC}" --arg h "${HOST}" '[
    {
      ddsource: $s, hostname: $h, service: "lab1-broken",
      status: "SEVERE",
      message: "status に SEVERE を入れた。先頭が s なので OK 扱いになる。"
    },
    {
      ddsource: $s, hostname: $h, service: "lab1-broken",
      status: "error"
    },
    {
      ddsource: $s, hostname: $h, service: "lab1-broken",
      status: "info",
      ddtags: "env=study;team=platform",
      message: "ddtags の区切りを間違えた。正しくは env:study,team:platform。"
    },
    {
      ddsource: $s, hostname: $h, service: "lab1-broken",
      status: "info",
      msg: "キー名を message ではなく msg にした。それでも本文として表示される。"
    }
  ]')"
  echo "ℹ これから「わざと間違ったログ」を送ります。"
  echo "  送信自体は成功します (202)。壊れるのは Datadog 側の見え方です。"
  echo
  echo "  Log Explorer で service:lab1-broken を開き、次を確認してください。"
  echo "    1 本目 SEVERE   : 行の色が赤ではなく緑 (OK) になっていないか"
  echo "    2 本目 (本文なし): 本文の欄に JSON がそのまま出ていないか"
  echo "    3 本目 ddtags   : env:study で絞り込めるか (絞り込めないのが正解)"
  echo "    4 本目 msg      : 本文として表示されてしまっていないか"
  echo
  show_and_send "わざと間違えた 4 本" "${BODY}"
  ;;

azure)
  # Azure リソースログ (Key Vault AuditEvent) そっくりの形を 1 本送る。
  #
  # ⚠ ここが Lab 1 の山場。
  #
  #    ddsource を付けずに送ると、Datadog は「どの integration のログか」を
  #    判断できないため、Azure 用のパイプラインが当たらない。
  #    結果として:
  #      - status が空 (resultType=Success を解釈してくれない)
  #      - service が空 (resourceId から導出してくれない)
  #      - operationName などが records[] の下にネストしたまま
  #
  #    この「素の状態」を見ておくと、Lab 2 でフォワーダー経由のログが
  #    きちんと整形されて届くことの意味が分かる。
  #    整形しているのは転送の仕組みではなく、Datadog 側のパイプラインである。
  BODY="$(jq -n '[
    {
      ddsource: "til-lab-azure-raw",
      service: "lab1-azure-shaped",
      message: {
        records: [
          {
            time: "2026-12-10T04:05:06.7890123Z",
            resourceId: "/SUBSCRIPTIONS/00000000-0000-0000-0000-000000000000/RESOURCEGROUPS/RG-DDLOGS-DATADOG-LOGS/PROVIDERS/MICROSOFT.KEYVAULT/VAULTS/KV-DDLOGS-ABC123",
            operationName: "SecretList",
            category: "AuditEvent",
            resultType: "Success",
            resultSignature: "OK",
            durationMs: 12,
            callerIpAddress: "203.0.113.10",
            correlationId: "11111111-2222-3333-4444-555555555555",
            identity: { claim: { appid: "99999999-8888-7777-6666-555555555555" } },
            level: "Information",
            location: "japaneast",
            properties: {
              id: "https://kv-ddlogs-abc123.vault.azure.net/secrets",
              clientInfo: "AZURECLI/2.60.0",
              requestUri: "https://kv-ddlogs-abc123.vault.azure.net/secrets?api-version=7.4",
              httpStatusCode: 200
            }
          }
        ]
      }
    }
  ]')"
  echo "ℹ Azure の Key Vault AuditEvent そっくりの JSON を 1 本送ります。"
  echo "  ddsource は意図的に Azure 用の値にしていません。"
  echo "  Log Explorer で開いて、status と service が空であること、"
  echo "  operationName が records[] の下に埋まっていることを確認してください。"
  echo
  show_and_send "Azure 形式の JSON を 1 本" "${BODY}"
  ;;

gzip)
  # gzip 圧縮して送る。
  # 本番のフォワーダーは必ず圧縮して送る (転送量が課金に影響するため)。
  # Content-Encoding: gzip ヘッダが必要。
  require_cmd gzip
  BODY="$(jq -n --arg s "${SRC}" --arg h "${HOST}" '[
    {
      ddsource: $s, hostname: $h, service: "lab1-gzip",
      status: "info",
      message: "gzip 圧縮して送ったログ。Content-Encoding: gzip ヘッダが必要。"
    }
  ]')"
  show_and_send "gzip で 1 本" "${BODY}" --gzip
  ;;

raw)
  # 任意の JSON 配列を送る。上限やエラーの挙動を自分で試すとき用。
  #
  # 上限 (公式):
  #   非圧縮ペイロード 5 MB / 単一ログ 1 MB / 配列 1,000 件
  #   推奨サイズは 25 KB
  [[ -n "${2:-}" ]] || die "使い方: $0 raw '<JSON 配列>'"
  echo "${2}" | jq . >/dev/null 2>&1 || die "JSON として解釈できません。配列になっているか確認してください。"
  show_and_send "任意のペイロード" "${2}"
  ;;

*)
  die "使い方: $0 {simple|attrs|broken|azure|gzip|raw <JSON>}"
  ;;
esac

cat <<EOT

✅ 送信しました (HTTP 202 なら成功です)。

  ログはメトリクスと違って数秒で現れます。待ち時間はほぼありません。

  次にやること:
    1. Log Explorer で確認する
         https://app.${DD_SITE}/logs
         検索窓に: source:${SRC}
    2. CLI でも同じことができます
         ./scripts/dd-search-logs.sh query 'source:${SRC}'

  ⚠ 404 が返った場合、送信先ホストを疑ってください。
     ログは api.${DD_SITE} ではなく http-intake.logs.${DD_SITE} です。
  ⚠ 403 が返った場合、DD_API_KEY と DD_SITE の組み合わせを疑ってください。

EOT
