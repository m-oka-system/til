#!/usr/bin/env bash
#
# Lab 2: Web App に HTTP リクエストを送って azure.app_services.* を動かす。
#
# アプリコードはデプロイしていないので Azure の既定ページが返りますが、
# メトリクス (requests / http2xx / average_response_time / bytes_sent) は
# それでもきちんと記録されます。
#
# 使い方:
#   ./scripts/gen-webapp-traffic.sh          # 既定 100 リクエスト
#   ./scripts/gen-webapp-traffic.sh 300

source "$(dirname "$0")/_common.sh"

require_cmd curl terraform

ITERATIONS="${1:-100}"
URL="$(tf_out web_app_url)"

echo "Web App: ${URL}"
echo "HTTP GET を ${ITERATIONS} 回送ります。"
echo

# bash 3.2 (macOS 標準) でも動くよう連想配列は使わない
ok=0
other=0
other_codes=""

for i in $(seq 1 "${ITERATIONS}"); do
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "${URL}" || echo "000")"
  case "${code}" in
  2*)
    ok=$((ok + 1))
    ;;
  *)
    other=$((other + 1))
    case " ${other_codes} " in
    *" ${code} "*) : ;;
    *) other_codes="${other_codes} ${code}" ;;
    esac
    ;;
  esac
  printf '\r  %3d / %3d' "${i}" "${ITERATIONS}"
done

echo
echo
echo "=== 結果 ==="
echo "  2xx         : ${ok}"
echo "  それ以外    : ${other}${other_codes:+  (ステータス:${other_codes})}"

cat <<'EOT'

Datadog 側での見え方 (2〜10 分後):

  azure.app_services.requests               リクエスト総数
  azure.app_services.http2xx                2xx の数
  azure.app_services.average_response_time  平均応答時間
  azure.app_services.memory_working_set     使用メモリ

  azure.web_serverfarms.cpu_percentage      App Service Plan の CPU
  azure.web_serverfarms.number_of_sites     プラン上のサイト数

メモ: F1 (Free) ティアは 1 日の CPU 時間に上限があり、使い切ると
      アプリが一時停止して 403 が返ります。学習の範囲なら問題になりませんが、
      大量にリクエストを送るのは避けてください。
EOT
