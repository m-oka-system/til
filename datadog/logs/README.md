# Azure PaaS → Datadog ログ収集 入門カリキュラム

Azure の PaaS サービスのログを Datadog に取り込むまでを、**手を動かしながら**
ステップバイステップで学ぶ教材です。

姉妹教材の [メトリクス収集](../metrics/README.md) と対になっていますが、
**この教材は単独で完走できます**。先にメトリクス教材をやる必要はありません。

- **Azure リソース**: Terraform で作る
- **Datadog の設定**: GUI または CLI (Datadog API) で行う
- **転送方式**: Datadog の現推奨である **Automated Log Forwarding**
  (Event Hub 方式は公式が legacy 扱いにしているので使わない)
- **認証**: **アプリ登録も OIDC も不要**。フォワーダーが API キーで送る
- **課金**: ラボ中だけ立てて即削除する前提で、少額の固定費を許容する

---

## まずここだけ読めば全体像がわかる

メトリクスとログでは、**データの流れる向きが逆**です。

```text
 ■ メトリクス (姉妹教材)

   Azure ┌──────────────┐          Datadog
         │ Azure Monitor├──────────→ 読みに来る (pull)
         └──────────────┘
         Azure 側に建てるものは「身分証」だけ


 ■ ログ (この教材)

   Azure ┌─────────┐  ┌──────────┐  ┌──────────────┐   Datadog
         │ Key Vault├─→│ 診断設定  ├─→│ Storage      │
         └─────────┘  └──────────┘  └──────┬───────┘
                                            │ 読む
                                    ┌───────┴────────┐
                                    │ Container Apps ├──→ 送りつける (push)
                                    │ jobs           │
                                    └────────────────┘
         Azure 側にコンピュートとストレージが建つ
```

だからログでは必要なものが入れ替わります。

| | メトリクス | ログ |
| --- | --- | --- |
| Datadog に渡す Azure 権限 | `Monitoring Reader` | **不要** |
| Entra ID のアプリ登録 | 必要 (認証に使う) | **ロール無しで 1 件**。UI 導線を出すためだけ |
| 有効化の操作 | **不要** | **診断設定が必須** |
| 課金 | 課金ホスト数 | **取り込み GB + インデックス件数** |

> [!IMPORTANT]
> **ログ収集に Entra ID のアプリ登録は要りません。**
> Datadog から Azure を読みに来ないので、Datadog に権限を渡す必要がないためです。
> 代わりに必要なのは「**あなた自身が**フォワーダーをデプロイする権限」です。
> → 詳しくは [docs/00-overview.md](docs/00-overview.md)

---

## カリキュラムの進め方

所要時間は全部で 3〜4 時間。**Lab 1 だけなら 50 分**で、Azure も課金も不要です。

| # | 章 | 内容 | 目安 |
| --- | --- | --- | --- |
| 0 | [全体像を理解する](docs/00-overview.md) | pull と push の違い。転送方式の選択肢。コストの構造 | 20 分 |
| 1 | [事前準備](docs/01-prerequisites.md) | アカウント・権限・CLI ツール・API キー・コストの前提 | 20 分 |
| 2 | [ログの構造を理解する](docs/02-log-anatomy.md) | 予約属性・パイプライン・Azure ログの生の形・量の試算 | 30 分 |
| 3 | **[Lab 1: HTTP Logs Intake でログを 1 本送る](docs/03-lab1-http-intake.md)** | **Azure 不要・課金ゼロ**でログモデルを固める | 30 分 |
| 4 | **[Lab 2: Azure の本物のログを流す](docs/04-lab2-forwarding.md)** | 転送をデプロイし、経路と「誰が何を作るか」を理解する | 50 分 |
| 5 | [Lab 3: パイプラインでログを使える形にする](docs/05-lab3-pipeline.md) | 属性のリマップ・ファセット・標準属性に寄せる | 40 分 |
| 6 | [Lab 4: ログの監視とコストを制御する](docs/06-lab4-monitor-cost.md) | アラートと、**取り込み量の制御** | 40 分 |
| 7 | [トラブルシューティング](docs/07-troubleshooting.md) | ログが出ないときの 6 ステップの切り分け | 必要時 |
| 8 | [後片付け](docs/08-cleanup.md) | 課金を止める。**診断設定の消し忘れが最大の事故** | 15 分 |
| 9 | [リファレンス](docs/99-reference.md) | ログカテゴリ・予約属性・API 一覧・用語集 | 随時 |

> **はじめての人へ**: 章 0 → 1 → 2 を読んで **Lab 1** まで進めれば、
> 「ログが Datadog に入る仕組み」は理解できます。
> Lab 1 は Azure サブスクリプションも課金も不要なので、
> **ここだけで終えても安全**です。
>
> Lab 2 からは実際にお金が動きます。
> **先に [第 1 章 1-7](docs/01-prerequisites.md) のコストの前提と
> [第 8 章](docs/08-cleanup.md) を読んでください。**

---

## リポジトリの構成

```text
.
├── README.md                          ← いまここ
├── docs/                              カリキュラム本体 (読み物 + 手順)
├── terraform/                         ログを出す Azure リソースの定義
│   ├── versions.tf                    プロバイダーのバージョン固定 (azuread は無い)
│   ├── providers.tf                   プロバイダー設定
│   ├── variables.tf                   入力変数 (全部コメント付き)
│   ├── main.tf                        Lab 2: リソースグループ + Key Vault
│   ├── outputs.tf                     Datadog 設定に使う値の出力
│   ├── lab2-manual-diag.tf.disabled   Lab 2 手順 9: 手書きの診断設定 (比較専用)
│   ├── lab3-webapp.tf.disabled        Lab 3 手順 6: App Service Plan F1 + Web App
│   ├── lab4-archive.tf.disabled       Lab 4 手順 8: アーカイブ用 Storage (読み物)
│   └── terraform.tfvars.example       コピーして使う設定ファイルの雛形
└── scripts/                           Datadog と Azure を CLI で操作する道具
    ├── 00-env.sh.example              API キーなどの環境変数の雛形
    ├── _common.sh                     共通処理 (直接実行しない)
    ├── dd-send-log.sh                 Lab 1: Intake API にログを送る
    ├── dd-search-logs.sh              ログが届いているか確認する
    ├── dd-pipeline-show.sh            Lab 3: パイプラインとプロセッサを読む
    ├── dd-logs-index.sh               Lab 4: 除外フィルタ / 保持期間 / 日次上限
    ├── dd-logs-metric.sh              Lab 4: Logs to Metrics
    ├── dd-create-log-monitor.sh       Lab 4: ログモニターを作る
    ├── az-forward-preview.sh          Lab 2: ⚠ 転送対象をデプロイ前に確認する
    ├── az-forwarder-show.sh           Lab 2: フォワーダーが作ったものを確認する
    ├── az-diag-settings.sh            第 8 章: 診断設定の一覧 / 削除
    ├── gen-keyvault-audit.sh          Lab 2: AuditEvent を発生させる
    └── gen-webapp-logs.sh             Lab 3: HTTP ログを発生させる
```

スクリプトは 3 系統に分かれています。

| 接頭辞 | 叩くもの | 例 |
| --- | --- | --- |
| `dd-` | Datadog API | `dd-send-log.sh` |
| `az-` | Azure CLI (確認と後片付け) | `az-diag-settings.sh` |
| `gen-` | ログを発生させる | `gen-keyvault-audit.sh` |

---

## 最短ルート

### Lab 1 だけ (Azure 不要・課金ゼロ・10 分)

```bash
cd "$(git rev-parse --show-toplevel)/datadog/logs"

cp -n scripts/00-env.sh.example scripts/00-env.sh   # -n: 既存を上書きしない
# → DD_SITE と DD_API_KEY を埋める
source scripts/00-env.sh

./scripts/dd-send-log.sh simple    # 最小のログを 1 本
./scripts/dd-send-log.sh attrs     # 予約属性を振って 6 本
./scripts/dd-send-log.sh azure     # Azure 形式の JSON を 1 本
```

Datadog の Log Explorer で `source:til-lab` を検索すれば**数秒で出ます**。

### Lab 2 まで (Azure が必要・少額課金)

```bash
# 1. Azure 側を作る (Key Vault とタグだけ。診断設定は書かない)
cd terraform
cp -n terraform.tfvars.example terraform.tfvars   # → subscription_id を埋める
terraform init
terraform apply

# 2. ⚠ 転送対象を先に確認する (ここを飛ばさない)
cd ..
./scripts/az-forward-preview.sh

# 3. Datadog UI から転送をセットアップする
#    Integrations → Microsoft Azure → Configure Log Forwarding
#    → サブスクリプションを選ぶ
#    → タグフィルタに dd_log_forward:true を入力する  ← 空欄で進まない
#    → 提示されたコマンドを Azure Cloud Shell に貼る

# 4. 何が作られたかを確認する
./scripts/az-forwarder-show.sh

# 5. ログを発生させて待つ
./scripts/gen-keyvault-audit.sh 10
./scripts/dd-search-logs.sh wait
```

> [!WARNING]
> **手順 2 を飛ばさないでください。**
>
> Automated Log Forwarding は**サブスクリプション単位**でしか対象を絞れません。
> リソースグループでは絞れず、制御手段は**タグフィルタだけ**です。
>
> タグフィルタを空欄にしてデプロイすると、このサブスクリプションの
> 無関係なリソース (他案件、本番環境、メトリクス教材のリソース) にも
> 診断設定が付き、そこから出るログがすべて課金対象になります。
>
> `az-forward-preview.sh` が「このフィルタでは何件が対象になるか」を
> デプロイ前に一覧表示します。

---

## 注意事項

- この教材は**学習専用**です。`terraform/providers.tf` の Key Vault 設定など、
  本番では避けるべき設定を「作って壊しやすいように」意図的に入れています。
  該当箇所にはコメントで明記してあります。
- Azure の価格や Datadog の課金単位は変わることがあります。
  金額が気になる場合は、必ず最新の公式価格ページで確認してください。
- 終わったら必ず [後片付け](docs/08-cleanup.md) をしてください。
- ⚠ **とくに診断設定の消し忘れを確認してください。**
  フォワーダーを消しても診断設定が残っていると、
  Azure はログを Storage に書き続けます。
  Datadog への取り込みは止まるので**請求書を見るまで気付きません**。

  ```bash
  ./scripts/az-diag-settings.sh list-all
  ```

- 教材中に「要検証」と書いてある箇所は、Datadog や Azure の実装に依存して
  値が変わる可能性がある部分です (属性名や `ddsource` の実値など)。
  実機で確認した値を使ってください。

---

目次 → [datadog/](../README.md) ／
姉妹教材 → [メトリクス収集](../metrics/README.md)
