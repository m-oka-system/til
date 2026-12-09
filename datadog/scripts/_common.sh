#!/usr/bin/env bash
# 各スクリプトから source される共通処理。直接実行はしない。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[1]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
TF_DIR="${REPO_ROOT}/terraform"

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

require_dd_env() {
  : "${DD_API_KEY:?DD_API_KEY が未設定です。scripts/00-env.sh を用意して source してください}"
  : "${DD_APP_KEY:?DD_APP_KEY が未設定です。scripts/00-env.sh を用意して source してください}"
  DD_SITE="${DD_SITE:-datadoghq.com}"
  DD_API="https://api.${DD_SITE}"
}

# Datadog のクエリで「この Lab のリソースだけ」を指すスコープを返す。
#
# 共有サブスクリプションでは、他案件の Key Vault や Storage も同じメトリクス名で
# 届く。{*} のまま使うと、それらを巻き込んだ値を見たりアラートを出したりしてしまう。
#
# terraform output が取れれば "resource_group:rg-xxx-datadog"、
# 取れなければ "*" にフォールバックする (terraform 未導入でも list は使えるように)。
lab_scope() {
  local rg
  rg="$(terraform -chdir="${TF_DIR}" output -raw resource_group_name 2>/dev/null)" || rg=""
  if [[ -n "${rg}" ]]; then
    printf 'resource_group:%s' "${rg}"
  else
    printf '*'
  fi
}

# terraform output から値を取り出す
tf_out() {
  terraform -chdir="${TF_DIR}" output -raw "$1" 2>/dev/null \
    || die "terraform output '$1' が取得できません。terraform/ で apply 済みか確認してください。"
}

# Datadog API を叩く。使い方: dd_api GET /api/v1/integration/azure [body]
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
