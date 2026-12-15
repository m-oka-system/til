#!/usr/bin/env bash
#
# Lab 2 / 手順 2: ⚠ 安全装置
# タグフィルタで「どのリソースが転送対象になるか」をデプロイ前に確認する。
#
# Datadog API ではなく az CLI を叩きます。
#
# ---- なぜこのスクリプトが必要なのか ----
#
# Automated Log Forwarding は「選んだサブスクリプションのリソースを
# discover して診断設定を自動で付ける」仕組みです。
# リソースグループ単位では絞れません。制御手段はタグフィルタだけです。
#
# つまりタグフィルタを設定せずにデプロイすると、
# このサブスクリプションにある無関係なリソース
# (メトリクス教材のリソース、他案件のリソース、本番環境) にも
# 診断設定が付き、そこから出るログがすべて課金対象になります。
#
# 「設定してから気付く」のでは遅いので、先にここで確認します。
#
# 使い方:
#   ./scripts/az-forward-preview.sh                      # terraform の既定フィルタで確認
#   ./scripts/az-forward-preview.sh 'dd_log_forward:true'
#   ./scripts/az-forward-preview.sh all                  # フィルタ無しだと何件になるか

source "$(dirname "$0")/_common.sh"

require_cmd az jq

SUB="$(az account show --query id -o tsv 2>/dev/null)" || die "az login してください。"
SUB_NAME="$(az account show --query name -o tsv 2>/dev/null)"

# 引数が無ければ terraform output から取る
FILTER="${1:-}"
if [[ -z "${FILTER}" ]]; then
  FILTER="$(terraform -chdir="${TF_DIR}" output -raw datadog_log_forwarding_tag_filter 2>/dev/null)" \
    || die "タグフィルタを特定できません。terraform apply 済みか、引数で 'key:value' を渡してください。"
fi

cat <<EOT
=== 転送対象の事前確認 ===

  サブスクリプション : ${SUB_NAME}
                       (${SUB})
  タグフィルタ       : ${FILTER}

EOT

# サブスクリプション全体のリソース数。これが「フィルタ無しの場合の上限」になる
TOTAL_ALL="$(az resource list --query 'length(@)' -o tsv 2>/dev/null || echo 0)"

if [[ "${FILTER}" == "all" ]]; then
  cat <<EOT
⚠ フィルタ無し (= タグフィルタを空欄にした場合) の想定結果

  このサブスクリプションのリソース総数: ${TOTAL_ALL} 件

  Automated Log Forwarding は、このうち「診断設定に対応している種別」すべてに
  診断設定を付けようとします。どれが対応しているかは Datadog 側の判断なので
  正確な件数は事前に分かりませんが、上限は ${TOTAL_ALL} 件です。

  種別ごとの内訳 (多い順):

EOT
  az resource list --query '[].type' -o tsv 2>/dev/null \
    | sort | uniq -c | sort -rn | head -25 \
    | awk '{ printf "    %5d  %s\n", $1, $2 }'

  cat <<'EOT'

  この一覧に、ログを出してほしくないリソース
  (本番環境、他案件、メトリクス教材のリソースなど) が含まれていないか
  必ず確認してください。含まれているならタグフィルタは必須です。

EOT
  exit 0
fi

# key:value を分解する
TAG_KEY="${FILTER%%:*}"
TAG_VALUE="${FILTER#*:}"

if [[ "${TAG_KEY}" == "${FILTER}" ]]; then
  die "タグフィルタは 'key:value' の形式で指定してください (例: dd_log_forward:true)。"
fi

echo "--- このフィルタに一致するリソース ---"
echo

# az resource list --tag は key=value 形式。タグフィルタの key:value とは区切り文字が違う
MATCHED="$(az resource list --tag "${TAG_KEY}=${TAG_VALUE}" \
  --query '[].{name:name, type:type, rg:resourceGroup, loc:location}' -o json 2>/dev/null || echo '[]')"

MATCHED_COUNT="$(echo "${MATCHED}" | jq 'length')"

if [[ "${MATCHED_COUNT}" -eq 0 ]]; then
  cat <<EOT
  (該当なし)

⚠ 1 件も一致していません。このままデプロイするとログは 1 件も来ません。

  確認すること:
    1. terraform apply は完了しているか
         terraform -chdir=terraform output -raw datadog_log_forwarding_tag_filter
    2. 実際にリソースに付いているタグを見る
         az resource list --query '[].{name:name, tags:tags}' -o jsonc
    3. タグのキーと値の大文字小文字が一致しているか

EOT
else
  echo "${MATCHED}" | jq -r '.[] | "  " + .loc + "  " + .rg + "  " + .type + "  " + .name'
  echo
  echo "  一致: ${MATCHED_COUNT} 件 / サブスクリプション全体 ${TOTAL_ALL} 件"
  echo

  # リージョンの内訳。フォワーダーはリージョンごとに建つので固定費に直結する
  echo "--- リージョンの内訳 (フォワーダーはリージョンごとに建ちます) ---"
  echo
  echo "${MATCHED}" | jq -r '.[].loc' | sort | uniq -c \
    | awk '{ printf "    %5d 件  %s\n", $1, $2 }'
  echo

  REGION_COUNT="$(echo "${MATCHED}" | jq -r '.[].loc' | sort -u | wc -l | tr -d ' ')"
  if [[ "${REGION_COUNT}" -gt 1 ]]; then
    cat <<EOT
  ⚠ 対象が ${REGION_COUNT} リージョンに散っています。
    フォワーダーが ${REGION_COUNT} 個建つので、その分だけ固定費が増えます。
    学習用途ではリージョンを 1 つに揃えることを推奨します。

EOT
  fi
fi

# メトリクス教材のリソースを巻き込んでいないかを明示的に確認する
echo "--- メトリクス教材のリソースを巻き込んでいないか ---"
echo
METRICS_HIT="$(echo "${MATCHED}" | jq -r '[.[] | select(.rg | test("datadog$"))] | length')"
if [[ "${METRICS_HIT}" -gt 0 ]]; then
  cat <<EOT
  ⚠ メトリクス教材のものと思われるリソースグループ (末尾が -datadog) が
    ${METRICS_HIT} 件含まれています。

    タグのキーを見直してください。
    メトリクス教材は App Service Plan に datadog = "true" を付けているので、
    タグフィルタに datadog:true を指定すると巻き込みます。
    この教材の既定値 dd_log_forward:true を使ってください。

EOT
else
  echo "  ✅ 含まれていません。"
  echo
fi

cat <<EOT

次にやること:

  この一覧が意図したものだけなら、Datadog UI で転送をセットアップします。

    1. Datadog UI → Integrations → Microsoft Azure → Configuration タブ
    2. [Configure Log Forwarding]  (アプリ登録が 0 件だと表示されません)
    3. Setup script をコピーし、Azure Cloud Shell (bash) で実行する
       ⚠ 実行したまま終了させず、ブラウザのタブに戻る
    4. Select Subscriptions で対象のトグルを ON にする
    5. 下に現れる Log Filtering の "Filter logs by tags" に次を入力する

         ${FILTER}

  ⚠ "Filter logs by tags" は画面上「optional」と表示されますが、
     空欄にすると選んだサブスクリプションの対応リソースすべてが対象になります。
     上の一致件数と見比べて、必ず入力してください。

  詳細は docs/04-lab2-forwarding.md の手順 3 を参照してください。

EOT
