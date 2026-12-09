# Azure PaaS → Datadog メトリクス収集 入門カリキュラム

Azure の PaaS サービスのメトリクスを Datadog に取り込むまでを、**手を動かしながら**
ステップバイステップで学ぶ教材です。

- **Azure リソース**: Terraform で作る
- **Datadog の設定**: GUI または CLI (Datadog API) で行う
- **認証**: クライアントシークレット (パスワード) を**一切使わない**。
  OIDC ワークロード ID フェデレーション (Datadog の "Secretless Auth") を使う
- **課金**: Key Vault / Storage / App Service Free ティアなど、
  **置いておくだけでは課金が発生しない (または 1 円未満の) リソース**だけを使う

---

## まずここだけ読めば全体像がわかる

Datadog は Azure に**エージェントを入れません**。代わりに、

```text
   あなたの Azure サブスクリプション              Datadog (SaaS)
  ┌────────────────────────────────┐        ┌──────────────────┐
  │                                │        │                  │
  │  Key Vault ┐                   │        │                  │
  │  Storage   ├→ Azure Monitor ───┼────────┼→ 約 2 分ごとに    │
  │  App Svc   ┘   (メトリクスの保管)│  読む   │  ポーリングして   │
  │                                │   ↑    │  メトリクス化     │
  │  Entra ID アプリ登録 ───────────┼───┘    │                  │
  │   (Monitoring Reader = 読み取り専用)      │                  │
  └────────────────────────────────┘        └──────────────────┘
```

という形で、**Azure Monitor の API を外から読む**だけです。

だから必要なものは次の 3 つしかありません。

1. メトリクスを出す Azure リソース (Key Vault など)
1. Datadog が名乗るための Entra ID のアプリ登録
1. そのアプリ登録に付ける `Monitoring Reader` ロール (読み取り専用)

この教材では、2 と 3 に**パスワードを使いません**。
Azure 側に「Datadog が発行した OIDC トークンなら信じる」という信頼設定を 1 つ置き、
Datadog は毎回その場で短命トークンを受け取ります。
→ 詳しくは [docs/02-secretless-auth.md](docs/02-secretless-auth.md)

---

## カリキュラムの進め方

所要時間は全部で 2〜3 時間。Lab 1 だけなら 40 分ほどです。

| # | 章 | 内容 | 目安 |
| --- | --- | --- | --- |
| 0 | [全体像を理解する](docs/00-overview.md) | Datadog が Azure のメトリクスを取る仕組み。登場人物の整理 | 15 分 |
| 1 | [事前準備](docs/01-prerequisites.md) | アカウント・権限・CLI ツール・Datadog の API キー | 20 分 |
| 2 | [なぜパスワードが要らないのか](docs/02-secretless-auth.md) | OIDC フェデレーションの仕組み。マネージド ID が使えない理由 | 20 分 |
| 3 | **[Lab 1: Key Vault のメトリクスを出す](docs/03-lab1-keyvault.md)** | ここが本番。最小構成で端から端まで通す | 40 分 |
| 4 | [Lab 2: 監視対象の PaaS を増やす](docs/04-lab2-paas.md) | Storage / App Service を追加し、名前空間とタグの扱いを学ぶ | 30 分 |
| 5 | [Lab 3: 収集範囲とコストを制御する](docs/05-lab3-scope.md) | 収集対象の絞り込み。Datadog 側の課金の考え方 | 25 分 |
| 6 | [Lab 4: ダッシュボードとモニター](docs/06-lab4-dashboard-monitor.md) | 取ったメトリクスを可視化し、アラートを作る | 30 分 |
| 7 | [トラブルシューティング](docs/07-troubleshooting.md) | メトリクスが出ないときの切り分け手順 | 必要時 |
| 8 | [後片付け](docs/08-cleanup.md) | 課金を止める。消し忘れやすいもの | 10 分 |
| 9 | [リファレンス](docs/99-reference.md) | 名前空間一覧・用語集・公式ドキュメントへのリンク | 随時 |

> **はじめての人へ**: 章 0 → 1 → 2 を読んで Lab 1 まで進めれば、
> 「Azure のメトリクスを Datadog で見る」は完成します。
> Lab 2 以降は応用なので、日を分けても大丈夫です。

---

## リポジトリの構成

```text
.
├── README.md                      ← いまここ
├── docs/                          カリキュラム本体 (読み物 + 手順)
├── terraform/                     Azure リソースと Entra ID の定義
│   ├── versions.tf                プロバイダーのバージョン固定
│   ├── providers.tf               プロバイダー設定
│   ├── variables.tf               入力変数 (全部コメント付き)
│   ├── main.tf                    Lab 1: リソースグループ + Key Vault
│   ├── datadog-identity.tf        アプリ登録 + OIDC 信頼 + ロール割り当て
│   ├── lab2-paas.tf.disabled      Lab 2 で有効化する PaaS 群
│   ├── outputs.tf                 Datadog 設定に使う値の出力
│   └── terraform.tfvars.example   コピーして使う設定ファイルの雛形
└── scripts/                       Datadog 側を CLI で操作する道具
    ├── 00-env.sh.example          API キーなどの環境変数の雛形
    ├── _common.sh                 共通処理 (直接実行しない)
    ├── dd-azure-create.sh         Datadog に Azure を登録する
    ├── dd-azure-list.sh           登録内容を確認する
    ├── dd-azure-scope.sh          収集範囲を絞る / 戻す (Lab 3)
    ├── dd-azure-delete.sh         登録を削除する (第 8 章)
    ├── dd-check-metrics.sh        メトリクスが届いているか確認する
    ├── dd-create-monitor.sh       モニター (アラート) を作る (Lab 4)
    ├── gen-keyvault-traffic.sh    Key Vault のメトリクスを動かす
    └── gen-webapp-traffic.sh      Web App のメトリクスを動かす
```

---

## 最短ルート (全体の流れだけ先に見たい人向け)

```bash
# 0. 準備
az login
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
cp scripts/00-env.sh.example scripts/00-env.sh
# → それぞれ値を埋める (Issuer / Subject は Datadog UI から取得)

# 1. Azure 側を作る (Key Vault + アプリ登録 + OIDC 信頼 + ロール)
cd terraform
terraform init
terraform apply

# 2. Datadog 側に登録する (シークレットなし)
cd ..
source scripts/00-env.sh
./scripts/dd-azure-create.sh

# 3. メトリクスを動かして確認する
./scripts/gen-keyvault-traffic.sh
sleep 300
./scripts/dd-check-metrics.sh list
```

ただし **手順 1 の前に Datadog UI から Issuer / Subject を取得する必要があります**。
その理由と取得方法は [Lab 1](docs/03-lab1-keyvault.md) で説明します。

---

## 注意事項

- この教材は**学習専用**です。`terraform/providers.tf` の Key Vault 設定など、
  本番では避けるべき設定を「作って壊しやすいように」意図的に入れています。
  該当箇所にはコメントで明記してあります。
- Azure の価格や Datadog の課金単位は変わることがあります。
  金額が気になる場合は、必ず最新の公式価格ページで確認してください。
- 終わったら必ず [後片付け](docs/08-cleanup.md) をしてください。
