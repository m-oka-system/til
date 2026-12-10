#!/usr/bin/env bash
#
# Lab 2 / 手順 5, Lab 3 / 手順 4, Lab 4 / 手順 2:
# Key Vault の AuditEvent を発生させる。
#
# Key Vault の AuditEvent は「データプレーン API を 1 回叩いたら 1 レコード」
# という素直な対応になっています。メトリクスと違って
# 「何件のログが出るか」を完全に制御できるので、
# ログのコスト感を掴むのに向いた題材です。
#
#   1 レコード ≒ 1〜2 KB。既定の 10 周 (40 コール) でも 80 KB 程度なので
#   取り込み課金は実質ゼロです。
#
# 使い方:
#   ./scripts/gen-keyvault-audit.sh              # 既定 10 周 (成功ログ 40 件)
#   ./scripts/gen-keyvault-audit.sh 30           # 周回数を指定
#   ./scripts/gen-keyvault-audit.sh denied       # 失敗する呼び出しを出す (既定 10 周)
#   ./scripts/gen-keyvault-audit.sh denied 20    # 失敗を 20 周

source "$(dirname "$0")/_common.sh"

require_cmd az terraform jq

VAULT="$(tf_out key_vault_name)"
VAULT_URI="$(tf_out key_vault_uri)"

MODE="success"
LOOPS=10

if [[ "${1:-}" == "denied" ]]; then
  MODE="denied"
  LOOPS="${2:-10}"
elif [[ -n "${1:-}" ]]; then
  LOOPS="$1"
fi

[[ "${LOOPS}" =~ ^[0-9]+$ ]] || die "周回数は数値で指定してください。"

case "${MODE}" in
success)
  cat <<EOT
=== 成功する AuditEvent を発生させます ===

  Key Vault : ${VAULT}
  周回数     : ${LOOPS} (1 周で 4 コール = 合計 $((LOOPS * 4)) レコード)

  叩く API (すべて読み取りのみ。中身は一切変更しません):
    az keyvault secret list        -> operationName: SecretList
    az keyvault key list           -> operationName: KeyList
    az keyvault certificate list   -> operationName: CertificateList
    az keyvault show               -> operationName: VaultGet

  いずれも resultType = Success で記録されます。

EOT

  i=1
  while [[ "${i}" -le "${LOOPS}" ]]; do
    az keyvault secret list --vault-name "${VAULT}" -o none 2>/dev/null || true
    az keyvault key list --vault-name "${VAULT}" -o none 2>/dev/null || true
    az keyvault certificate list --vault-name "${VAULT}" -o none 2>/dev/null || true
    az keyvault show --name "${VAULT}" -o none 2>/dev/null || true
    printf '\r  %3d / %3d 周' "${i}" "${LOOPS}"
    i=$((i + 1))
  done
  printf '\n'
  TOTAL=$((LOOPS * 4))
  ;;

denied)
  # 失敗するログを作る。
  #
  # terraform/main.tf は自分自身に Key Vault Reader だけを付けている。
  # Reader はメタデータの一覧 (list) は許可するが、
  # シークレットの中身の読み取り (show) は許可しない。
  # だから下の 2 種類はどちらも失敗する。
  #
  #   1. 403 Forbidden  : 権限はあるがロールが足りない (az 経由)
  #   2. 401 Unauthorized : そもそも認証ヘッダを付けない (curl で直接)
  #
  # ⚠ 失敗しても AuditEvent は記録される。これが重要な性質で、
  #    「誰が何を拒否されたか」が監視できる理由になっている。
  require_cmd curl

  cat <<EOT
=== 失敗する AuditEvent を発生させます ===

  Key Vault : ${VAULT}
  周回数     : ${LOOPS} (1 周で 3 コール = 合計 $((LOOPS * 3)) レコード)

  叩く API (すべて意図的に失敗させます):
    az keyvault secret show (存在しない名前)  -> 403 / 404
    curl (Authorization ヘッダなし)           -> 401 x 2

  ⚠ 失敗したリクエストでも AuditEvent は記録されます。
    resultType = Failure になるので、Lab 3 の status remapper と
    Lab 4 のアラートの題材になります。

EOT

  i=1
  while [[ "${i}" -le "${LOOPS}" ]]; do
    # 403 または 404。Key Vault Reader では中身を読めない
    az keyvault secret show --vault-name "${VAULT}" --name "no-such-secret-${i}" -o none 2>/dev/null || true

    # 401。認証ヘッダを付けずにデータプレーンを直接叩く。
    # az を経由しないので 1 回あたりが速く、件数を稼ぎやすい。
    curl -s -o /dev/null "${VAULT_URI%/}/secrets?api-version=7.4" || true
    curl -s -o /dev/null "${VAULT_URI%/}/keys?api-version=7.4" || true

    printf '\r  %3d / %3d 周' "${i}" "${LOOPS}"
    i=$((i + 1))
  done
  printf '\n'
  TOTAL=$((LOOPS * 3))
  ;;
esac

cat <<EOT

✅ $((TOTAL)) 件程度の AuditEvent を発生させました。
   概算の取り込み量: $((TOTAL * 2)) KB 前後 (1 レコード 2 KB として)

  ⚠ ここからが待ち時間です。ログの経路は段数が多いので、
    メトリクスより素直に時間がかかります。

      Key Vault → 診断設定 → Storage Account → フォワーダー → Datadog

    初回 (診断設定を付けた直後)  : 公式で最大 90 分
    2 回目以降                   : 2〜5 分程度

  次にやること:
    ./scripts/dd-search-logs.sh wait        # 届くまでポーリング
    ./scripts/dd-search-logs.sh recent 60   # 直近 60 分を 1 回だけ見る

EOT
