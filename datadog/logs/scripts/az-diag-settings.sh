#!/usr/bin/env bash
#
# 第 8 章 / ステップ②: 診断設定の一覧と削除。
#
# ⚠ ログ教材でいちばん起きる課金事故は「診断設定の消し忘れ」です。
#
#    フォワーダー (Container Apps jobs と Storage Account) を消しても、
#    診断設定が残っていると Azure はログを Storage に書き続けます。
#    Datadog への取り込みは止まるので請求書を見るまで気付きません。
#
#    公式も「リソースを削除・リネーム・移動するなら診断設定も削除せよ。
#    残っていると再作成時に適用され、ログ収集が再開する」と警告しています。
#
# 使い方:
#   ./scripts/az-diag-settings.sh list        # この Lab のリソースの診断設定
#   ./scripts/az-diag-settings.sh list-all    # サブスクリプション全体を走査
#   ./scripts/az-diag-settings.sh delete      # この Lab の分を削除 (確認あり)

source "$(dirname "$0")/_common.sh"

require_cmd az jq

SUB_NAME="$(az account show --query name -o tsv 2>/dev/null)" || die "az login してください。"
MODE="${1:-list}"

# 1 リソースの診断設定を 1 行で出す。
# 出力形式: <設定名>\t<リソース名>\t<リソース ID>
list_for_resource() {
  local rid="$1"
  # az のレスポンスは配列 [...] のことも {"value":[...]} のこともある。
  # `.value` を配列に適用すると jq がエラーになるので `.value?` で退避する。
  az monitor diagnostic-settings list --resource "${rid}" -o json 2>/dev/null \
    | jq -r --arg rid "${rid}" '
        (.value? // .)[]?
        | .name + "\t" + ($rid | split("/") | last) + "\t" + $rid
      ' || true
}

########################################
# この Lab のリソースを列挙する
#
# terraform output から取れるものを対象にする。
# lab3-webapp.tf を有効化していない場合は web_app_id が取れないので、
# エラーを無視して進む。
########################################
lab_resource_ids() {
  local id
  for out in key_vault_id web_app_id; do
    id="$(terraform -chdir="${TF_DIR}" output -raw "${out}" 2>/dev/null)" || continue
    [[ -n "${id}" ]] && echo "${id}"
  done
}

case "${MODE}" in
list)
  cat <<EOT
=== この Lab のリソースに付いている診断設定 ===

  サブスクリプション : ${SUB_NAME}

EOT

  FOUND=0
  while read -r rid; do
    [[ -z "${rid}" ]] && continue
    while IFS=$'\t' read -r name resname _; do
      [[ -z "${name}" ]] && continue
      printf '  %-30s on  %s\n' "${name}" "${resname}"
      FOUND=$((FOUND + 1))
    done < <(list_for_resource "${rid}")
  done < <(lab_resource_ids)

  if [[ "${FOUND}" -eq 0 ]]; then
    echo "  ✅ 診断設定は残っていません。"
    echo
    echo "  後片付けの観点では、これが望ましい状態です。"
  else
    echo
    echo "  件数: ${FOUND} 件"
    echo
    echo "  ⚠ 後片付け中にこれが残っている場合、ログが Storage に"
    echo "    書かれ続けています。削除してください:"
    echo "      ./scripts/az-diag-settings.sh delete"
  fi
  ;;

list-all)
  cat <<EOT
=== サブスクリプション全体の診断設定を走査します ===

  サブスクリプション : ${SUB_NAME}

  ⚠ 全リソースに 1 件ずつ問い合わせるので時間がかかります。
    リソース数が多い環境では数分かかることがあります。

  これを実行する理由:
    Automated Log Forwarding はサブスクリプション単位で動くため、
    タグフィルタが意図より広かった場合、自分が知らないリソースにも
    診断設定が付いています。後片付けではそれを見つける必要があります。

EOT

  read -r -p "走査を開始しますか? [y/N] " answer || answer=""
  [[ "${answer}" == "y" || "${answer}" == "Y" ]] || die "中止しました。"
  echo

  ALL_IDS="$(az resource list --query '[].id' -o tsv 2>/dev/null || echo "")"
  TOTAL="$(echo "${ALL_IDS}" | grep -c . || true)"
  echo "  対象リソース: ${TOTAL} 件"
  echo

  i=0
  FOUND=0
  while read -r rid; do
    [[ -z "${rid}" ]] && continue
    i=$((i + 1))
    printf '\r  走査中 %3d / %3d' "${i}" "${TOTAL}"
    while IFS=$'\t' read -r name resname rfull; do
      [[ -z "${name}" ]] && continue
      printf '\r'
      printf '  %-30s on  %-30s (%s)\n' \
        "${name}" "${resname}" "$(echo "${rfull}" | awk -F/ '{print $(NF-2)"/"$(NF-1)}')"
      FOUND=$((FOUND + 1))
    done < <(list_for_resource "${rid}")
  done < <(echo "${ALL_IDS}")
  printf '\r%-40s\n' " "

  if [[ "${FOUND}" -eq 0 ]]; then
    echo "  ✅ 診断設定は 1 件も見つかりませんでした。"
  else
    echo "  合計: ${FOUND} 件"
    echo
    echo "  ⚠ この Lab と無関係なリソースが含まれていないか確認してください。"
    echo "    含まれている場合、タグフィルタが広すぎた可能性があります。"
    echo "    個別に削除するには:"
    echo "      az monitor diagnostic-settings delete --name <設定名> --resource <リソース ID>"
  fi
  ;;

delete)
  cat <<EOT
=== この Lab のリソースの診断設定を削除します ===

  サブスクリプション : ${SUB_NAME}

EOT

  # 削除対象を先に全部集めて見せる
  TARGETS=""
  while read -r rid; do
    [[ -z "${rid}" ]] && continue
    while IFS=$'\t' read -r name resname rfull; do
      [[ -z "${name}" ]] && continue
      TARGETS="${TARGETS}${name}	${resname}	${rfull}
"
    done < <(list_for_resource "${rid}")
  done < <(lab_resource_ids)

  if [[ -z "${TARGETS}" ]]; then
    echo "  ✅ 削除するものはありません。"
    exit 0
  fi

  echo "--- 削除対象 ---"
  echo
  printf '%s' "${TARGETS}" | while IFS=$'\t' read -r name resname _; do
    [[ -z "${name}" ]] && continue
    printf '  %-30s on  %s\n' "${name}" "${resname}"
  done
  echo

  cat <<'EOT'
⚠ 削除すると、このリソースから Azure Monitor へのログのエクスポートが止まります。

   Datadog が付けた診断設定を手で削除しても、コントロールプレーンが
   次回の実行で付け直すことがあります。恒久的に止めるには、
   先に Automated Log Forwarding 自体をアンインストールしてください
   (第 8 章 ステップ①)。

EOT

  read -r -p "削除しますか? [y/N] " answer || answer=""
  [[ "${answer}" == "y" || "${answer}" == "Y" ]] || die "中止しました。"
  echo

  printf '%s' "${TARGETS}" | while IFS=$'\t' read -r name resname rfull; do
    [[ -z "${name}" ]] && continue
    printf '  削除中: %-30s on %s ... ' "${name}" "${resname}"
    if az monitor diagnostic-settings delete --name "${name}" --resource "${rfull}" -o none 2>/dev/null; then
      echo "OK"
    else
      echo "失敗 (権限を確認してください)"
    fi
  done

  cat <<'EOT'

✅ 削除しました。

  念のため消え残りを確認してください:
    ./scripts/az-diag-settings.sh list
    ./scripts/az-diag-settings.sh list-all

EOT
  ;;

*)
  die "使い方: $0 {list|list-all|delete}"
  ;;
esac
