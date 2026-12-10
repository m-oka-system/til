# 第 1 章 事前準備

> ゴール: Lab 1 を始められる状態を作る。あわせて「ログを有効にすると
> 何に課金されるのか」を、お金が動く前に把握しておく。

---

## 1-1. 必要なもの一覧

重要なのは、**Lab によって必要なものが違う**ことです。

| | Lab 1 | Lab 2 以降 |
| --- | --- | --- |
| Datadog アカウント | 必要 | 必要 |
| Datadog の API キー | 必要 | 必要 |
| Datadog のアプリケーションキー | 不要 (※) | 必要 |
| **Azure サブスクリプション** | **不要** | 必要 |
| Azure の権限 | 不要 | 5 つのロール ([1-6](#1-6-azure-側に必要な権限-lab-2-以降)) |
| `curl` / `jq` | 必要 | 必要 |
| `terraform` / `az` | 不要 | 必要 |
| 課金 | **ゼロ** | 少額 |

※ CLI で検索の答え合わせをする (`dd-search-logs.sh`) ならアプリケーションキーも必要です。
GUI の Log Explorer で確認するだけなら API キーだけで足ります。

> [!NOTE]
> **Azure サブスクリプションを持っていなくても Lab 1 はできます。**
> ログのデータモデルはそこで完全に身につくので、
> 「Azure は後で用意する」という進め方でも問題ありません。

---

## 1-2. CLI ツールの用意

```bash
# 確認
terraform version
az version
jq --version
curl --version
```

未インストールなら Homebrew で入ります。

```bash
brew install terraform azure-cli jq
```

### Lab 2 で追加で必要な拡張

Automated Log Forwarding が建てた Container Apps jobs を確認するために、
`az` の拡張が必要です。

```bash
az extension add --name containerapp
```

> [!NOTE]
> これを入れ忘れると Lab 2 の手順 4 で `az containerapp job list` が失敗します。
> `scripts/az-forwarder-show.sh` はその場合に案内を出すようにしてあります。

---

## 1-3. Datadog アカウントと Log Management

[Datadog の無料トライアル](https://www.datadoghq.com/free-datadog-trial/) で作れます。

ログについては、メトリクスと違って確認すべきことが 1 つあります。

### Log Management が使えるか

Datadog の Log Management は**メトリクスとは別の製品**です。
トライアルには通常含まれていますが、既存の契約で使う場合は
Logs が契約に含まれているか確認してください。

確認方法: 左メニューに **Logs** があり、
Logs → Configuration → Indexes に `main` という名前のインデックスが見えること。

```text
Datadog UI
 └─ Logs
     ├─ Explorer          ← ログを検索する画面。Lab 1 で使う
     ├─ Live Tail         ← 届いたログを素のまま流し見する。第 7 章で使う
     └─ Configuration
         ├─ Pipelines     ← Lab 3 で使う
         ├─ Indexes       ← Lab 4 で使う
         └─ Generate Metrics  ← Lab 4 で使う
```

`main` インデックスは新規 org に最初から存在します。
この教材はこれを使い回し、Lab 4 で設定を変更して、第 8 章で元に戻します。

---

## 1-4. Datadog 側に必要な権限

ログで独特なのは、**「送る権限」と「設定を読み書きする権限」が別物**だという点です。

| やること | 必要なキー | 必要な権限 | 使う Lab |
| --- | --- | --- | --- |
| ログを送る (Intake) | **API キーのみ** | ― | Lab 1 |
| ログを検索する | API + アプリ | `logs_read_data` | 全体 |
| パイプラインを読む | API + アプリ | `logs_read_config` | Lab 3 |
| パイプラインを作る | API + アプリ | `logs_write_processors` | Lab 3 |
| インデックスを変更する | API + アプリ | `logs_modify_indexes` | Lab 4 |
| Logs to Metrics を作る | API + アプリ | `logs_write_metrics` | Lab 4 |
| モニターを作る | API + アプリ | `monitors_write` | Lab 4 |

> [!IMPORTANT]
> **Intake にアプリケーションキーは不要です。**
> ログの送信は API キー 1 本で通ります。
> これは「ログを送るだけのシステム (フォワーダー、アプリ) に
> 設定変更の権限まで渡さなくていい」という設計です。
>
> Lab 1 がアプリケーションキーなしで始められるのもこのためです。

Datadog Admin ロールなら上記すべてを満たします。

---

## 1-5. API キーとアプリケーションキーを発行する

### (1) API キー

Datadog UI → 右下のアカウント名 → **Organization Settings** → **API Keys** → **+ New Key**

> [!WARNING]
> **ログでは API キーの意味が重いです。**
>
> API キーは「**この組織にログを書き込む権限そのもの**」です。
> 漏洩すると第三者が偽のログを注入でき、監視を汚染できます
> (本物のアラートを埃に埋める、偽の監査記録を作る、など)。
>
> メトリクスのキー以上に扱いに注意してください。
> この教材では `scripts/00-env.sh` に置き、`.gitignore` で除外しています。

### (2) アプリケーションキー

Datadog UI → **Organization Settings** → **Application Keys** → **+ New Key**

Lab 1 だけなら不要です。Lab 2 以降と、CLI で検索の答え合わせをする場合に必要です。

### (3) Datadog サイトの確認

ブラウザのアドレスバーを見て、自分のサイトを確認します。

| ブラウザの URL | `DD_SITE` に入れる値 |
| --- | --- |
| `app.datadoghq.com` | `datadoghq.com` |
| `us3.datadoghq.com` | `us3.datadoghq.com` |
| `us5.datadoghq.com` | `us5.datadoghq.com` |
| `app.datadoghq.eu` | `datadoghq.eu` |
| `ap1.datadoghq.com` | `ap1.datadoghq.com` |
| `ap2.datadoghq.com` | `ap2.datadoghq.com` |

> [!WARNING]
> **ログの送信先ホストはメトリクスと違います。**
>
> ```text
> 設定 API : https://api.<DD_SITE>/...
> ログ送信 : https://http-intake.logs.<DD_SITE>/api/v2/logs
> ```
>
> `api.` に送ると 404 になります。ホスト名の間違いは
> ログが届かないときに**最初に疑うべき場所**です。
>
> また `DD_SITE` を間違えると、403 で弾かれるか、
> 悪いケースでは別の組織に入ってしまい「送れているのに見つからない」状態になります。

---

## 1-6. Azure 側に必要な権限 (Lab 2 以降)

ここが**メトリクス教材といちばん違う**部分です。

メトリクス教材では「Datadog に `Monitoring Reader` を与える」話でした。
ログでは Datadog に何も与えません。代わりに、
**あなた自身**がフォワーダーをデプロイするための権限を持っている必要があります。

| ロール | スコープ | 何のために必要か |
| --- | --- | --- |
| `Monitoring Reader` | サブスクリプション | コントロールプレーンがリソースを列挙する |
| `Monitoring Contributor` | サブスクリプション | **診断設定を有効化する** |
| `Contributor` | リソースグループ | Storage Account と Container Apps jobs を管理する |
| `Reader and Data Access` | リソースグループ | Storage Account の `listKeys` を呼ぶ |
| `Container Apps Jobs Contributor` | コントロールプレーンの RG | コントロールプレーンを更新する |

サブスクリプションの `Owner` または `Contributor` + `User Access Administrator` なら
すべて満たします。学習用のサブスクリプションなら通常これで足ります。

自分の権限を確認するコマンド:

```bash
az login
az account show --query '{subscription:name, id:id, tenant:tenantId}' -o jsonc

# 自分に付いているロールを見る
az role assignment list \
  --assignee "$(az ad signed-in-user show --query id -o tsv)" \
  --query '[].{role:roleDefinitionName, scope:scope}' -o table
```

> [!WARNING]
> **ARM テンプレート経路だけが追加の権限を要求します。**
>
> Automated Log Forwarding のセットアップには 2 つの経路があります。
>
> | 経路 | 追加で必要な権限 |
> | --- | --- |
> | Datadog UI → Cloud Shell にコマンドを貼る | 上の表のとおり |
> | Azure Portal で ARM テンプレートを実行 | **管理グループの権限** |
>
> この教材は前者を本線にします。管理グループの権限は
> 個人の学習用サブスクリプションでは持っていないことが多いためです。

### 対応していない環境

> [!NOTE]
> Automated Log Forwarding は **Azure commercial (public) cloud 専用**です。
> Azure Government と Azure China では使えません。
> 該当する場合は手動構成 (ARM テンプレート) を検討してください。

---

## 1-7. コストの前提を確認する

**お金が動く前にここを読んでください。**

この教材は「**ラボ中だけ立てて即削除する**」前提で、少額の固定費を許容します。

### Azure 側

| リソース | 課金 | 目安 |
| --- | --- | --- |
| Key Vault (Standard) | API 操作数ベース | 学習での数百コールは実質 0 円 |
| App Service Plan F1 | **無料** | 0 円 |
| Storage Account (`ddlogstorage*`) | 容量 + 操作 | ログ数十 KB なら月数円未満 |
| Container Apps jobs | 実行時間 | 無料枠の範囲に収まることが多い |
| 診断設定のエクスポート | 転送量 | 量に比例 |

> [!NOTE]
> Container Apps には月あたりの無料枠があり、コントロールプレーンのような
> 定期実行のジョブは枠内に収まることが多いです。
> ただし**フォワーダーはリージョンごとに建つ**ので、
> 対象リソースを複数リージョンに散らすと数が増えます。
> `scripts/az-forward-preview.sh` がリージョンの内訳を出すようにしてあります。

### Datadog 側 ← こちらが本番

| 課金軸 | 単位 | 減らす方法 |
| --- | --- | --- |
| **取り込み (Ingest)** | GB | Azure 側で出す量を減らすしかない |
| **インデックス (Index)** | イベント件数 x 保持期間 | 除外フィルタ / サンプリング / 保持期間 |

> [!WARNING]
> **診断設定を 1 つ付けた瞬間から取り込み課金が走ります。**
>
> そして Automated Log Forwarding は**サブスクリプション単位**でしか
> 対象を絞れません。リソースグループでは絞れません。
>
> タグフィルタを設定せずにデプロイすると、このサブスクリプションにある
> 無関係なリソース (他案件、本番環境、メトリクス教材のリソース) にも
> 診断設定が付き、そこから出るログがすべて課金対象になります。
>
> **Lab 2 では必ず手順 2 の事前確認を実行してください。**
> `scripts/az-forward-preview.sh` が「このタグフィルタでは何件が対象になるか」を
> デプロイ前に一覧表示します。

具体的な単価は変動するので書きません。
[Datadog の価格ページ](https://www.datadoghq.com/pricing/) で確認してください。

### 事故を防ぐ 3 つの習慣

1. **専用のサブスクリプションを使う** (可能なら)。これがいちばん安全です
1. **デプロイ前に `az-forward-preview.sh` を実行する**
1. **[第 8 章](08-cleanup.md) を先に読んでおく**。片付ける順番を間違えると課金が続きます

---

## 1-8. 設定ファイルの雛形をコピーしておく

```bash
cd "$(git rev-parse --show-toplevel)/datadog/logs"

# Datadog のキー (Lab 1 から必要)
cp scripts/00-env.sh.example scripts/00-env.sh

# Azure の設定 (Lab 2 から必要)
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
```

どちらも `.gitignore` 済みなのでコミットされません。

`scripts/00-env.sh` を開いて値を埋めます。

```bash
export DD_SITE="datadoghq.com"
export DD_API_KEY="（1-5 で発行した API キー）"
export DD_APP_KEY="（1-5 で発行したアプリケーションキー。Lab 1 では空でもよい）"
export DD_LOGS_INDEX="main"
export DD_NOTIFY=""
```

読み込みます。

```bash
source scripts/00-env.sh
```

> [!NOTE]
> `scripts/_common.sh` は `00-env.sh` があれば自動で読み込みます。
> ただし現在のシェルに環境変数を残したい場合は手で `source` してください。

`terraform/terraform.tfvars` は Lab 2 で埋めます。
**OIDC の issuer / subject を入れる欄はありません。**
ログ収集にアプリ登録が要らないからです ([第 0 章 0-2](00-overview.md))。

---

## 1-9. チェックリスト

### Lab 1 を始めるために必要なもの

次が全部 ✅ なら [Lab 1](03-lab1-http-intake.md) に進めます。

- [ ] `curl --version` と `jq --version` が通る
- [ ] Datadog の左メニューに **Logs** がある
- [ ] Logs → Configuration → Indexes に `main` が見える
- [ ] API キーを発行した
- [ ] `scripts/00-env.sh` をコピーして `DD_SITE` と `DD_API_KEY` を埋めた
- [ ] `source scripts/00-env.sh` を実行した

動作確認:

```bash
./scripts/dd-send-log.sh simple
```

`[HTTP 202]` が返れば成功です。
`404` ならホスト名、`403` ならキーかサイトを疑ってください。

### Lab 2 以降を始めるために必要なもの

- [ ] `terraform version` と `az version` が通る
- [ ] `az extension add --name containerapp` を実行した
- [ ] `az login` 済みで、`az account show` が目的のサブスクリプションを指している
- [ ] [1-6](#1-6-azure-側に必要な権限-lab-2-以降) の権限がある
- [ ] アプリケーションキーを発行して `DD_APP_KEY` を埋めた
- [ ] `terraform/terraform.tfvars` をコピーした
- [ ] **[第 8 章](08-cleanup.md) に目を通した** (片付ける順番を知っておく)
- [ ] **[1-7](#1-7-コストの前提を確認する) のコストの前提を読んだ**

---

## 1-10. この章の確認クイズ

1. HTTP Logs Intake にログを送るのに必要なキーは何ですか？
1. `Monitoring Contributor` は誰の何のために必要ですか？
1. ARM テンプレート経路だけが追加で要求する権限は何ですか？
1. Lab 1 を始めるのに Azure サブスクリプションは必要ですか？
1. ログの送信先ホストと、設定 API のホストはどう違いますか？

<details>
<summary>答え</summary>

1. API キーだけです。アプリケーションキーは不要で、これは
   「ログを送るだけのシステムに設定変更権限を渡さなくていい」という設計です。
1. **あなた自身**が必要です。Automated Log Forwarding のコントロールプレーンが
   診断設定を有効化するために使います。Datadog に与える権限ではありません。
1. 管理グループの権限です。Datadog UI → Cloud Shell の経路なら不要なので、
   この教材はそちらを本線にしています。
1. 不要です。Lab 1 は curl で Datadog に直接送るだけなので、
   Azure リソースも課金も発生しません。
1. ログ送信は `https://http-intake.logs.<DD_SITE>/api/v2/logs`、
   設定 API は `https://api.<DD_SITE>/...` です。
   `api.` にログを送ると 404 になります。

</details>

---

前 ← [第 0 章 全体像を理解する](00-overview.md) ／
次 → [第 2 章 ログの構造を理解する](02-log-anatomy.md)
