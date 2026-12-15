# 第 8 章 後片付け

> ゴール: 課金を完全に止める。ログ教材は「消し忘れると課金が続くもの」が
> メトリクス教材より多い。順番を間違えないこと。
>
> 所要時間: 15 分

---

## 8-0. 片付ける順番と、なぜこの順番なのか

> [!IMPORTANT]
> **順番を間違えると課金が止まりません。**
>
> ```text
> ① 診断設定を止める      ← 蛇口を閉める
> ② フォワーダーを消す
> ③ Azure リソースを消す
> ④ Datadog 側の設定を戻す
> ```

### なぜ診断設定が最初なのか

```text
❌ 間違った順番 (フォワーダーを先に消す)

   フォワーダーを消す
     → Datadog への転送は止まる
     → ⚠ 診断設定は残っている
     → Azure はログを Storage に書き続ける
     → Storage の容量とエクスポート料金が増え続ける
     → Datadog には来ないので気付かない
     → 請求書を見て初めて分かる
```

Microsoft 公式も次のように警告しています。

> リソースを削除・リネーム・移動するなら診断設定も削除せよ。
> 残っていると再作成時に適用され、ログ収集が再開する。

### メトリクス教材との違い

| | メトリクス | ログ |
| --- | --- | --- |
| 消し忘れの対象 | Entra ID アプリ登録、孤児のロール割り当て | **診断設定**、Storage、Container Apps |
| 消し忘れたときの影響 | 不要な権限が残る (課金はされない) | **課金が続く** |
| 気付きやすさ | 気付かなくても害が小さい | **請求書まで気付かない** |

メトリクス教材の消し忘れは「衛生上よくない」程度ですが、
ログの消し忘れは**お金が出続けます**。

---

## 8-1. ステップ①: Automated Log Forwarding をアンインストールする

Azure Cloud Shell を **Bash モード**で開いて実行します。

```bash
wget https://ddazurelfo.blob.core.windows.net/uninstall/uninstall.py
python uninstall.py
```

`wget` がない環境では `curl` で代替できます。

```bash
curl -O https://ddazurelfo.blob.core.windows.net/uninstall/uninstall.py
python uninstall.py
```

スクリプトはサブスクリプション内のインスタンスを発見し、
削除対象を選ばせ、確認を求めてから削除します。

> [!WARNING]
> **このスクリプトが診断設定も削除するかは未検証です。**
>
> 公式ドキュメントに明記がありません。
> Container Apps jobs と Storage Account だけを消して、
> **診断設定を残す可能性があります**。
>
> だからステップ② で必ず自分の目で確認します。
> ここを飛ばさないでください。

---

## 8-2. ステップ②: 診断設定の消え残りを確認して消す

**この教材でいちばん重要な後片付けです。**

### この Lab のリソースを確認する

```bash
cd "$(git rev-parse --show-toplevel)/datadog/logs"
./scripts/az-diag-settings.sh list
```

```text
=== この Lab のリソースに付いている診断設定 ===

  ✅ 診断設定は残っていません。
```

これが出れば OK です。残っていた場合:

```bash
./scripts/az-diag-settings.sh delete
```

### サブスクリプション全体を走査する

> [!IMPORTANT]
> **タグフィルタが意図より広かった場合、自分が知らないリソースにも
> 診断設定が付いています。**
>
> Automated Log Forwarding はサブスクリプション単位で動くので、
> Lab 2 の手順 2 で対象を絞り損じていた場合、
> 無関係なリソースにも付いています。

```bash
./scripts/az-diag-settings.sh list-all
```

全リソースに 1 件ずつ問い合わせるので時間がかかりますが、
**一度は実行してください**。

```text
=== サブスクリプション全体の診断設定を走査します ===

  対象リソース: 47 件

  ✅ 診断設定は 1 件も見つかりませんでした。
```

この Lab と無関係なリソースが出てきた場合は個別に削除します。

```bash
az monitor diagnostic-settings delete \
  --name "<設定名>" \
  --resource "<リソース ID>"
```

> [!NOTE]
> **コントロールプレーンが生きていると付け直されます。**
>
> 診断設定を手で削除しても、コントロールプレーンが次回の実行で
> また付けます。だからステップ① を先にやる必要があります。
>
> 「消したのに復活する」場合はステップ① が完了していません。

---

## 8-3. ステップ③: フォワーダーのリソースを確認して消す

```bash
./scripts/az-forwarder-show.sh
```

次の 3 つが消えていることを確認します。

| 確認するもの | 名前の特徴 |
| --- | --- |
| Storage Account | `ddlogstorage` で始まる |
| Container Apps jobs | コントロールプレーン + フォワーダー |
| コントロールプレーンのリソースグループ | `dd-log-forwarding-rg` など |

残っている場合は手で消します。

```bash
# Storage Account
az storage account list \
  --query "[?starts_with(name, 'ddlogstorage')].{name:name, rg:resourceGroup}" -o table

# Container Apps jobs
az containerapp job list --query '[].{name:name, rg:resourceGroup}' -o table

# リソースグループごと消すのがいちばん確実
az group delete --name "dd-log-forwarding-rg" --yes
```

> [!WARNING]
> **Container Apps Environment も消えているか確認してください。**
>
> Container Apps jobs を消しても Environment が残ることがあります。
> Consumption ワークロードプロファイルなら待機中の課金はありませんが、
> 構成が残るのは衛生上よくありません。
>
> ```bash
> az containerapp env list --query '[].{name:name, rg:resourceGroup}' -o table
> ```

---

## 8-4. ステップ④: Terraform で作ったものを消す

### 有効化した .tf.disabled を戻す

Lab 中に `mv` で有効化したファイルがあれば、先に `destroy` します。

```bash
cd terraform

# どれが有効化されているか確認
ls -1 *.tf
```

`lab2-manual-diag.tf` / `lab3-webapp.tf` / `lab4-archive.tf` が
あれば、それも含めて destroy されます。

```bash
terraform destroy
```

`destroy` が終わったら拡張子を戻します (git の作業ツリーを汚さないため)。

```bash
for f in lab2-manual-diag lab3-webapp lab4-archive; do
  [ -f "$f.tf" ] && mv "$f.tf" "$f.tf.disabled"
done
ls -1 *.tf*
```

### Key Vault の論理削除に注意

```bash
# 論理削除された Key Vault が残っていないか
az keyvault list-deleted --query '[].{name:name, scheduledPurgeDate:properties.scheduledPurgeDate}' -o table
```

`providers.tf` で `purge_soft_delete_on_destroy = true` にしてあるので
通常は自動で完全削除されますが、残っていた場合:

```bash
az keyvault purge --name "<Key Vault 名>"
```

> [!NOTE]
> 論理削除された Key Vault 自体に課金はありません。
> ただし同じ名前を作り直せないので、学習をやり直すときに困ります。

---

## 8-5. ステップ⑤: Datadog 側を戻す

Azure 側の課金は止まりました。次は Datadog 側の設定を元に戻します。

### (1) ログモニターを削除する

Datadog UI → **Monitors** → **Manage Monitors** →
`managed_by:curl` と `signal:logs` タグで絞り込んで削除。

CLI でも消せます。

```bash
source scripts/00-env.sh

# 一覧から id を探す
curl -sS "https://api.${DD_SITE}/api/v1/monitor" \
  -H "DD-API-KEY: ${DD_API_KEY}" \
  -H "DD-APPLICATION-KEY: ${DD_APP_KEY}" \
  | jq -r '.[] | select(.tags[]? == "signal:logs") | "\(.id)\t\(.name)"'

# 削除
curl -sS -X DELETE "https://api.${DD_SITE}/api/v1/monitor/<ID>" \
  -H "DD-API-KEY: ${DD_API_KEY}" \
  -H "DD-APPLICATION-KEY: ${DD_APP_KEY}"
```

### (2) Logs to Metrics を削除する

```bash
./scripts/dd-logs-metric.sh show
./scripts/dd-logs-metric.sh delete til.logs.keyvault.audit_count
./scripts/dd-logs-metric.sh delete til.logs.keyvault.duration_avg
```

> [!NOTE]
> 削除しても、過去に生成されたメトリクスのデータは消えません。
> 新しいログからの生成が止まるだけです。
> カスタムメトリクスの課金は停止します。

### (3) ⚠ インデックスの設定を元に戻す

**これを忘れると、将来のログが意図せず除外され続けます。**

Lab 4 の手順 6 で保存したバックアップを使います。

```bash
./scripts/dd-logs-index.sh restore /tmp/dd-index-backup.json
```

バックアップを取っていなかった場合は手で戻します。

```bash
# 現在の状態を確認
./scripts/dd-logs-index.sh show

# 除外フィルタを削除
./scripts/dd-logs-index.sh exclude-remove 'noisy-vaultget'

# 保持期間を元に戻す (既定は 15 日)
./scripts/dd-logs-index.sh retention 15
```

> [!WARNING]
> **日次上限を設定したまま忘れると危険です。**
>
> 将来この org で本番のログを扱うとき、上限に達した時点で
> インデックスが止まります。しかも設定したことを覚えていないので
> 原因にたどり着けません。
>
> ```bash
> ./scripts/dd-logs-index.sh show
> # → 「日次上限: (未設定)」に戻っているか確認
> ```

### (4) 自作パイプラインを削除する

Datadog UI → **Logs** → **Configuration** → **Pipelines**

Lab 3 で作ったものを削除します。

- `Azure Key Vault (self-made)`
- `Azure App Service (self-made)`

> [!NOTE]
> **既製の integration pipeline は消さないでください。**
> 「既製」と表示されているものは読み取り専用で、
> そもそも削除できないようになっています。

### (5) ファセットと saved view を削除する

Log Explorer の左メニューでファセットを右クリック → **Remove**。

Lab 3 で作ったもの:

- `@operationName` / `@resultType` / `@category` / `@network.client.ip`
- `@durationMs` (Measure)

Saved Views は左上の **Saved Views** から削除します。

> [!NOTE]
> ファセットと saved view に課金はありません。
> 衛生上の片付けなので、org を学習専用に使っているなら
> 残しておいても問題ありません。

### (6) アーカイブ設定を削除する (設定した場合)

Datadog UI → **Logs** → **Configuration** → **Archives** から削除。

---

## 8-6. 消え残りチェックリスト

| 確認するもの | 確認方法 | 課金が続くか |
| --- | --- | --- |
| **診断設定** | `./scripts/az-diag-settings.sh list-all` | ⚠ **続く** |
| Storage Account (`ddlogstorage*`) | `./scripts/az-forwarder-show.sh` | ⚠ **続く** |
| Container Apps jobs | 同上 | ⚠ **続く** |
| Container Apps Environment | `az containerapp env list` | 構成が残るだけ |
| Terraform のリソース | `terraform -chdir=terraform state list` | ⚠ **続く** (Key Vault など) |
| 論理削除された Key Vault | `az keyvault list-deleted` | ❌ しない |
| **Datadog のインデックス設定** | `./scripts/dd-logs-index.sh show` | ❌ しない (が将来の事故要因) |
| **Logs to Metrics** | `./scripts/dd-logs-metric.sh show` | ⚠ **続く** (カスタムメトリクス) |
| ログモニター | Datadog UI の Monitors | ❌ しない |
| 自作パイプライン | `./scripts/dd-pipeline-show.sh` | ❌ しない |
| ファセット / saved view | Log Explorer | ❌ しない |
| アーカイブ設定 | Datadog UI の Archives | ❌ しない (Storage は課金) |

---

## 8-7. 残しておいて良いもの

| もの | 課金 | 残してよいか |
| --- | --- | --- |
| Datadog の API キー / アプリケーションキー | なし | 残して OK。使い回せる。ただし不要なら消すほうが安全 |
| Datadog アカウント | トライアル期間内はなし | 残して OK |
| `main` インデックスそのもの | なし | 削除できない。設定を既定に戻せば十分 |
| 既製の integration pipeline | なし | 読み取り専用。削除できない |
| `terraform/.terraform.lock.hcl` | — | Git にコミットすべきファイル。残す |
| `terraform/terraform.tfvars` | — | ローカルのみ。Git 管理外。残して OK |
| `scripts/00-env.sh` | — | **API キーが入っているので、不要なら消す** |
| `az` の `containerapp` 拡張 | なし | 残して OK |

> [!NOTE]
> **キーを消した場合、次に再開するときは新しく発行し直します。**
> 手順は [第 1 章 1-5](01-prerequisites.md) にあります。
> この教材はキーを新しく作る前提で書いてあるので、そのまま最初から進められます。

---

## 8-8. 最終チェックリスト

次が全部 ✅ なら完了です。

- [ ] `./scripts/az-diag-settings.sh list` が「残っていません」と出る
- [ ] **`./scripts/az-diag-settings.sh list-all` で 1 件も見つからない**
- [ ] `./scripts/az-forwarder-show.sh` で Storage / Container Apps が見つからない
- [ ] `terraform -chdir=terraform state list` が空
- [ ] `ls terraform/*.tf` が 5 本 (`.tf.disabled` が有効化されたまま残っていない)
- [ ] `az keyvault list-deleted` にこの Lab の Key Vault がない
- [ ] `./scripts/dd-logs-index.sh show` の除外フィルタが「(なし)」
- [ ] `./scripts/dd-logs-index.sh show` の日次上限が「(未設定)」
- [ ] `./scripts/dd-logs-metric.sh show` が「(まだありません)」
- [ ] Datadog の Monitors に `signal:logs` タグのモニターがない
- [ ] Datadog の Pipelines に `(self-made)` のパイプラインがない

### 数日後にもう一度確認する

> [!IMPORTANT]
> **Azure のコスト分析は反映に 1〜2 日かかります。**
>
> 片付けた数日後に Azure Portal → **コスト管理** → **コスト分析** を開き、
> 次が 0 に近づいているか確認してください。
>
> - Storage Account
> - Container Apps
> - ログのエクスポート (Azure Monitor)
>
> Datadog 側も Usage → Logs で取り込み量が止まっているか確認します。
>
> **「消したつもり」で終わらせず、数字で確認する**習慣が、
> ログ運用でいちばん役に立ちます。

---

## おつかれさまでした

このカリキュラムで学んだことを 1 枚で振り返ります。

| 章 | 学んだこと |
| --- | --- |
| 第 0 章 | メトリクスは pull、ログは push。ログにアプリ登録は不要 |
| 第 1 章 | Intake は API キーだけ。Azure 側は 5 つのロールが自分に必要 |
| 第 2 章 | 6 つの予約属性。パイプラインは遡及しない。量の試算 |
| Lab 1 | 課金ゼロでログモデルを固める。`ddsource` が整形の起点 |
| Lab 2 | 診断設定を付けるのは Datadog。対象はタグフィルタでしか絞れない |
| Lab 3 | 標準属性に寄せると横断検索ができる。`Result` を status にしない |
| Lab 4 | 課金は 2 軸。Ingest は Azure 側でしか減らない |
| 第 7 章 | 下流から切り分ける。Live Tail と検索の差が除外の証拠 |
| 第 8 章 | 蛇口 (診断設定) を先に閉める |

### もっとも持ち帰ってほしい 3 つ

1. **ログは「出さない」が最強のコスト対策。** Datadog 側の除外フィルタは
   Index しか下げず、Ingest 課金は続く
1. **パイプラインは遡及しない。** 本番にログを流す前に形を決める
1. **診断設定の消し忘れが課金を引きずる。** 片付けは蛇口から

姉妹教材の [メトリクス収集](../../metrics/README.md) と合わせると、
Azure の監視シグナルの両輪を押さえたことになります。

---

前 ← [第 7 章 トラブルシューティング](07-troubleshooting.md) ／
次 → [第 9 章 リファレンス](99-reference.md)
