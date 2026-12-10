#!/usr/bin/env bash
# 各スクリプトから source される共通処理。直接実行はしない。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[1]}")" && pwd)"
LAB_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
TF_DIR="${LAB_ROOT}/terraform"

# 00-env.sh があれば自動で読み込む
if [[ -f "${SCRIPT_DIR}/00-env.sh" ]]; then
  # shellcheck disable=SC1091
  source "${SCRIPT_DIR}/00-env.sh"
fi

die() {
  echo "ERROR: $*" >&2
  exit 1
}

require_cmd() {
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 || die "'$c' が見つかりません。インストールしてください。"
  done
}

# ログの送信 (Intake) だけに必要な検証。
#
# Intake は API キーだけで通る。アプリケーションキーは要らない。
# これは「ログを送る権限」と「設定を読み書きする権限」が別物だからで、
# Lab 1 を Datadog の設定権限なしで始められる理由でもある。
require_dd_api_key() {
  : "${DD_API_KEY:?DD_API_KEY が未設定です。scripts/00-env.sh を用意して source してください}"
  DD_SITE="${DD_SITE:-datadoghq.com}"
  DD_LOGS_INTAKE="https://http-intake.logs.${DD_SITE}"
}

# 設定 API (検索 / パイプライン / インデックス / モニター) に必要な検証。
# こちらはアプリケーションキーも必須。
require_dd_env() {
  : "${DD_API_KEY:?DD_API_KEY が未設定です。scripts/00-env.sh を用意して source してください}"
  : "${DD_APP_KEY:?DD_APP_KEY が未設定です。scripts/00-env.sh を用意して source してください}"
  DD_SITE="${DD_SITE:-datadoghq.com}"
  DD_API="https://api.${DD_SITE}"
  DD_LOGS_INTAKE="https://http-intake.logs.${DD_SITE}"
}

# ログ検索で「この Lab のログだけ」を指すクエリを返す。
#
# 共有サブスクリプションでは、他案件のリソースのログも同じ source で届く。
# `*` のまま検索すると、それらを巻き込んだ件数を見たりアラートを出してしまう。
#
# ⚠ メトリクス教材の lab_scope() は `resource_group:rg-xxx` というタグ検索を返したが、
#    ログでは同じことができない。
#
#    理由: タグやファセットでの絞り込みは「ファセットが定義されていること」が前提で、
#    それを作るのは Lab 3 の作業である。Lab 2 の段階ではまだ存在しない。
#    また Azure の診断ログの resourceId は大文字で入ることがあり、
#    属性の完全一致は空振りしやすい。
#
#    そこで Key Vault 名によるフリーテキスト検索にフォールバックしている。
#    ログ全体に対する部分一致なので、ファセットがなくても必ず引っかかる。
#    Lab 3 でファセットを作ったら、属性指定の検索に切り替えられる。
log_scope() {
  local kv
  kv="$(terraform -chdir="${TF_DIR}" output -raw key_vault_name 2>/dev/null)" || kv=""
  if [[ -n "${kv}" ]]; then
    printf '%s' "${kv}"
  else
    printf '*'
  fi
}

# terraform output から値を取り出す
tf_out() {
  terraform -chdir="${TF_DIR}" output -raw "$1" 2>/dev/null \
    || die "terraform output '$1' が取得できません。terraform/ で apply 済みか確認してください。"
}

# Datadog の設定 API を叩く。使い方: dd_api GET /api/v2/logs/events/search [body]
dd_api() {
  local method="$1" path="$2" body="${3:-}"
  local -a args=(
    -sS --fail-with-body
    -X "${method}"
    -H "Content-Type: application/json"
    -H "DD-API-KEY: ${DD_API_KEY}"
    -H "DD-APPLICATION-KEY: ${DD_APP_KEY}"
  )
  [[ -n "${body}" ]] && args+=(-d "${body}")
  curl "${args[@]}" "${DD_API}${path}"
}

# ログ送信 (Intake) を叩く。使い方: dd_logs_post '<JSON 配列>' [--gzip]
#
# ホストが api.* ではなく http-intake.logs.* である点に注意。
# ここを間違えると 404 や 403 になる。トラブルシュートで最初に疑う場所。
dd_logs_post() {
  local body="$1" gzip_mode="${2:-}"
  local -a args=(
    -sS --fail-with-body
    -w '\n[HTTP %{http_code}]\n'
    -X POST
    -H "Content-Type: application/json"
    -H "DD-API-KEY: ${DD_API_KEY}"
  )

  if [[ "${gzip_mode}" == "--gzip" ]]; then
    args+=(-H "Content-Encoding: gzip" --data-binary @-)
    printf '%s' "${body}" | gzip -c | curl "${args[@]}" "${DD_LOGS_INTAKE}/api/v2/logs"
  else
    args+=(-d "${body}")
    curl "${args[@]}" "${DD_LOGS_INTAKE}/api/v2/logs"
  fi
}

# 「N 分前」を ISO8601 (UTC) で返す。
#
# ログ検索 API の filter.from / filter.to に渡す。
# GNU date と BSD date (macOS) でオプションが違うので両対応にしてある。
iso8601_ago() {
  local min="${1:-15}"
  if date -u -v-"${min}"M '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null; then
    return 0
  fi
  date -u -d "${min} minutes ago" '+%Y-%m-%dT%H:%M:%SZ'
}
