#!/usr/bin/env bash
#
# Lab 4 / アラート体験: わざと失敗する Key Vault 呼び出しを出す。
#
# gen-keyvault-traffic.sh は成功する読み取りしか出さないので、
# 「異常を検知する」体験ができません。こちらは意図的に 4xx を作ります。
#
#   401 … 認証ヘッダなしでデータプレーン API を叩く
#         (資格情報が切れた / 設定ミスのクライアントの再現)
#   404 … 存在しないシークレットを取得する
#         (参照先を間違えているアプリの再現)
#
# どちらも「読み取りの失敗」なので、Key Vault の中身は一切変わりません。
# シークレットの作成・更新・削除は行いません。
#
# データプレーン用のトークンは最初に 1 回だけ取得し、あとは curl だけで回します
# (az コマンドは 1 回あたり 2 秒ほどかかるため)。
#
# 使い方:
#   ./scripts/gen-keyvault-errors.sh          # 既定 30 周 (401×60 + 404×30)
#   ./scripts/gen-keyvault-errors.sh 100      # 周回数を指定

source "$(dirname "$0")/_common.sh"

require_cmd az curl terraform

ITERATIONS="${1:-30}"
VAULT_NAME="$(tf_out key_vault_name)"
VAULT_URL="https://${VAULT_NAME}.vault.azure.net"

echo "Key Vault: ${VAULT_NAME}"
echo "失敗する読み取りを ${ITERATIONS} 周ぶん出します (1 周 = 401×2 + 404×1)。"
echo

# 404 を出すには「認証は通るが対象が無い」状態が必要なのでトークンを使う
TOKEN="$(az account get-access-token --resource https://vault.azure.net --query accessToken -o tsv)" \
  || die "データプレーン用のトークンを取得できません。az login を確認してください。"

count_401=0
count_404=0

for i in $(seq 1 "${ITERATIONS}"); do
  # 401: Authorization ヘッダを付けない
  for _ in 1 2; do
    curl -sS -o /dev/null "${VAULT_URL}/secrets?api-version=7.4" >/dev/null 2>&1 || true
    count_401=$((count_401 + 1))
  done

  # 404: 認証は通すが、存在しない名前を指定する
  curl -sS -o /dev/null -H "Authorization: Bearer ${TOKEN}" \
    "${VAULT_URL}/secrets/no-such-secret-xyz?api-version=7.4" >/dev/null 2>&1 || true
  count_404=$((count_404 + 1))

  printf '\r  %3d / %3d 周  (401: %3d 件 / 404: %3d 件)' \
    "${i}" "${ITERATIONS}" "${count_401}" "${count_404}"
done

cat <<EOT


✅ 完了しました (401: ${count_401} 件 / 404: ${count_404} 件)。

次に起きること:

  1. 2〜10 分後、Datadog に 4xx が届きます
       ./scripts/dd-check-metrics.sh query \\
         'sum:azure.keyvault_vaults.service_api_result{$(lab_scope),statuscodeclass:4xx}'

  2. 4xx モニターを作ってあれば、さらに数分でアラートになります
       ./scripts/dd-create-monitor.sh errors

  3. エラーを出すのをやめると、15 分ほどで自動的に復旧します

  ダッシュボードの「API 結果の内訳」でも 401 / 404 が増えるのが見えます。

EOT
