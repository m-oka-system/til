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

確認することは 1 つだけです。**左メニューに Logs があること。**

> [!NOTE]
> **Logs を開いて「Discover Datadog Log Management」という紹介ページが
> 出た場合、それが新規 org の正常な状態です。**
>
> ログを一度も受け取っていない org では、Log Explorer ではなく
> 製品紹介のページが表示されます。壊れているわけではありません。
>
> **Get Started** を押してオンボーディングに進んでください。
> 送信方法を選ぶ画面が出ますが、この教材は curl で直接送るので
> 画面の指示には従わなくて構いません。
> Lab 1 でログを 1 本送れば Log Explorer が使えるようになります。

この教材で使う Logs の画面は次の 4 つです。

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

> [!NOTE]
> **インデックスの確認は Lab 4 まで不要です。**
>
> Datadog は「アカウントごとに既定で 1 つのインデックス」を持ちます
> (公式: "By default, each new account gets a single index representing
> a monolithic set of all your logs.")。通常その名前は `main` です。
>
> ただしログが 1 件も届いていない段階では
> Configuration の画面に出てこないことがあります。
> **この時点で `main` を探す必要はありません。**
> 実際の名前は次のコマンドで確認できます (Lab 1 でログを送った後)。
>
> ```bash
> ./scripts/dd-logs-index.sh list
> ```
>
> `main` 以外だった場合は `scripts/00-env.sh` の `DD_LOGS_INDEX` を
> その名前に変えてください。

**この章での Log Management の動作確認は、Lab 1 でログを 1 本送ることです。**
[1-5 の (4)](#4-キーを環境変数ファイルに入れる) で実際に送って確かめます。

---

## 1-4. Datadog 側に必要な権限

ログで独特なのは、**「送る権限」と「設定を読み書きする権限」が別物**だという点です。

| やること | 必要なキー | 必要な権限 | 使う Lab |
| --- | --- | --- | --- |
| ログを送る (Intake) | **API キーのみ** | ― | Lab 1 |
| **フォワーダーをセットアップする** | **API + アプリ** | ― | **Lab 2** |
| ログを検索する | API + アプリ | `logs_read_data` | 全体 |
| パイプラインを読む | API + アプリ | `logs_read_config` | Lab 3 |
| パイプラインを作る | API + アプリ | `logs_write_pipelines` | Lab 3 |
| プロセッサを編集する | API + アプリ | `logs_write_processors` | Lab 3 |
| ファセットを作る | API + アプリ | `logs_write_facets` | Lab 3 |
| インデックスを変更する | API + アプリ | `logs_modify_indexes` | Lab 4 |
| 除外フィルタを編集する | API + アプリ | `logs_write_exclusion_filters` | Lab 4 |
| Logs to Metrics を作る | API + アプリ | `logs_generate_metrics` | Lab 4 |
| モニターを作る | API + アプリ | `monitors_write` | Lab 4 |
| モニターを一覧する | API + アプリ | `monitors_read` | 第 8 章 |

> [!IMPORTANT]
> **Intake にアプリケーションキーは不要です。**
> ログの送信は API キー 1 本で通ります。
> これは「ログを送るだけのシステム (フォワーダー、アプリ) に
> 設定変更の権限まで渡さなくていい」という設計です。
>
> Lab 1 がアプリケーションキーなしで始められるのもこのためです。

Datadog Admin ロールなら上記すべてを満たします。

---

## 1-5. Datadog の API キーとアプリケーションキーを発行する

**キーは新しく作る前提で書いています。**
メトリクス教材を終えて [第 8 章](../../metrics/docs/08-cleanup.md) で
キーを削除している場合も、ここから始められます。

Datadog は **2 種類のキー**を使います。これは混同しやすいので整理します。

| キー | 意味 | 発行場所 | この教材での用途 |
| --- | --- | --- | --- |
| **API キー** | 「どの組織にデータを送るか」を示す組織単位のキー | Organization Settings → **API Keys** | **ログの送信 (Lab 1 はこれだけ)** |
| **アプリケーションキー** | 「誰として操作するか」を示すユーザー単位のキー | Organization Settings → **Application Keys** | 検索・パイプライン・インデックス・モニター |

> [!NOTE]
> **Lab 1 は API キー 1 本だけで完走できます。**
> アプリケーションキーは Lab 2 以降と、CLI で検索の答え合わせをする場合に必要です。
> 急ぐなら (1) だけ済ませて Lab 1 に進み、(2) は後から追加しても構いません。

### (1) API キーを作る

1. Datadog 左下 (または右下) のアカウントメニュー → **Organization Settings**
1. 左メニューの **API Keys** → `+ New Key`
1. 名前 (例: `azure-logs-dev`) を入れて **Create Key**
1. 表示された値をコピーして控える

> [!WARNING]
> **ログでは API キーの意味が重いです。**
>
> API キーは「**この組織にログを書き込む権限そのもの**」です。
> 漏洩すると第三者が偽のログを注入でき、監視を汚染できます
> (本物のアラートを埃に埋める、偽の監査記録を作る、など)。
>
> メトリクスのキー以上に扱いに注意してください。
> この教材では `scripts/00-env.sh` に置き、`.gitignore` で除外しています。

### (2) アプリケーションキーを作る

1. 左メニューの **Application Keys** → `+ New Key`
1. **Name** に名前を入れる (例: `azure-logs-dev`)。空欄のままでは作成できません

   > ダイアログ上部に「Try a Personal Access Token instead」という案内が出ますが、
   > このカリキュラムでは**アプリケーションキーのまま進めてください**。
   > Personal Access Token は有効期限付きで、切れると Lab の途中で止まります。

1. **Select Scopes** を押す
1. スコープ選択画面で、検索ボックスを使って下表の 10 個にチェックを入れる
1. **Create Key** を押す
1. 表示されたキーの値をコピーして控える

> **重要**: ap2 や政府向けサイト、組織で One-Time Read が有効な場合、
> キーの値は**作成直後の 1 回しか表示されません**。必ずその場でコピーしてください。
> 控え忘れた場合は、作り直すのが早いです。

#### このカリキュラムで必要なスコープ

| スコープ | 用途 | 使う場面 |
| --- | --- | --- |
| `logs_read_data` | ログデータの**検索** | `dd-search-logs.sh` (全 Lab) |
| `logs_read_config` | パイプライン設定の**参照** | `dd-pipeline-show.sh` (Lab 3) |
| `logs_write_pipelines` | パイプラインの**作成** | Lab 3 の自作パイプライン |
| `logs_write_processors` | プロセッサの**編集** | Lab 3 の属性リマップ |
| `logs_write_facets` | ファセットの**作成** | Lab 3 手順 5 |
| `logs_modify_indexes` | インデックスの**変更** (保持期間・日次上限) | `dd-logs-index.sh` (Lab 4) |
| `logs_write_exclusion_filters` | 除外フィルタの**編集** | `dd-logs-index.sh` (Lab 4) |
| `logs_generate_metrics` | Logs to Metrics の**作成** | `dd-logs-metric.sh` (Lab 4) |
| `monitors_write` | モニターの**作成・削除** | `dd-create-log-monitor.sh` (Lab 4) |
| `monitors_read` | モニターの**一覧取得** | [第 8 章の後片付け](08-cleanup.md) |

> ログ系は「インデックスの変更 (`modify_indexes`)」と「除外フィルタ
> (`write_exclusion_filters`)」、「パイプライン (`write_pipelines`)」と
> 「プロセッサ (`write_processors`)」が**別々の権限**に分かれています。
> 揃えないとどこかの Lab で 403 になります。
>
> **スコープを 1 つも選ばずに作成した場合**、キーは「スコープなし (unscoped)」となり、
> 作成したユーザーの権限をそのまま引き継ぎます。手早く済ませたいならそれでも動きますが、
> 最小権限の練習も兼ねて上の 10 個を選ぶことをおすすめします。
> なお、自分が持っていない権限はスコープとして選べません (1-4 を参照)。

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

### (4) キーを環境変数ファイルに入れる

コピーした値をファイルに入れます。

```bash
cd "$(git rev-parse --show-toplevel)/datadog/logs"

# -n は「既存ファイルを上書きしない」。2 回実行しても埋めた値は消えない
cp -n scripts/00-env.sh.example scripts/00-env.sh
```

`scripts/00-env.sh` をエディタで開いて 3 行埋めます。

```bash
export DD_SITE="datadoghq.com"      # (3) で調べた値
export DD_API_KEY="（API キー）"
export DD_APP_KEY="（アプリケーションキー）"
```

> [!WARNING]
> **`xxxxxxxx...` のままにしないでください。**
> 雛形の値は `x` が並んだだけのダミーです。
> 書き換えずに実行すると `403 Forbidden` と
> `API key is missing or invalid` が返ります。
> この教材のスクリプトはダミーのまま実行すると専用のメッセージで止まります。

読み込んで動作確認します。

```bash
source scripts/00-env.sh
```

まず **API キーだけ**を確認します (Lab 1 で使う経路)。

```bash
./scripts/dd-send-log.sh simple
```

`[HTTP 202]` が返れば API キーは正常です。

次に **アプリケーションキーも含めて**確認します (Lab 2 以降で使う経路)。

```bash
./scripts/dd-search-logs.sh recent
```

直前に送ったログが返ってくれば**成功**です。

```text
=== 結果 (新しい順・最大 25 件) ===
  2026-12-15T04:50:39.718Z  [INFO]  lab1-manual  はじめての手送りログ。Azure はまだ登場していない。

  件数: 1
```

これで**送信と検索の両方**が確認できました。
API キーとアプリケーションキーがどちらも正しく、
ログが Datadog に入って検索できる状態になっています。

> [!NOTE]
> **「件数: 0」でも認証は通っています。**
>
> 送信から検索まで数秒かかることがあります。
> 0 件だった場合は少し待ってもう一度実行してください。
>
> Datadog は認証を先に検証するので、**件数に関わらず結果が表示された時点で
> 2 つのキーの認証は通っています**。
> キーや `DD_SITE` が誤っていれば、その手前で `403 Forbidden` になります。

<details>
<summary>エラーが出た場合</summary>

| 症状 | 原因と対処 |
| --- | --- |
| `DD_API_KEY が xxxx... のままです` | 雛形のダミー値のまま。(1) で作ったキーに書き換える |
| `403 Forbidden` / `API key is missing or invalid` | API キーが間違っているか、`DD_SITE` が実際のサイトと違う。ブラウザの URL と突き合わせる |
| `404 Not Found` (送信時のみ) | 送信先ホストの誤り。ログは `api.` ではなく `http-intake.logs.` に送る |
| `{"errors":["Authentication error"]}` | アプリケーションキーを設定していない。API キーだけでは検索系 API は叩けない |
| 一部のスクリプトだけ 403 になる | アプリケーションキーのスコープ不足。Application Keys でキーを開き、**Scopes** を編集して (2) の 10 個が入っているか確認する |
| `Could not resolve host: api.xxx` | `DD_SITE` の綴りミス。`https://` や `app.` を含めてはいけない |

</details>

---

## 1-6. Azure 側に必要な権限 (Lab 2 以降)

ここが**メトリクス教材といちばん違う**部分です。

メトリクス教材では「Datadog に `Monitoring Reader` を与える」話でした。
ログでは **Datadog に Azure の権限を与えません**。代わりに、
**あなた自身**がフォワーダーをデプロイするための権限を持っている必要があります。

> [!IMPORTANT]
> **下表のロールを手で付ける必要はありません。**
>
> これらはセットアップスクリプトが、作成する**マネージド ID に自動で割り当てる**
> ものです (Lab 2 手順 4 で実物を確認します)。
>
> あなたに必要なのは「**これらを割り当てられる権限**」のほうです。
> 具体的にはサブスクリプションの `Owner`、または
> `User Access Administrator` + `Contributor` 相当です。

| ロール | スコープ | 割り当て先 | 用途 |
| --- | --- | --- | --- |
| `Monitoring Reader` | サブスクリプション | `resources-task` | リソースを列挙する |
| `Monitoring Contributor` | サブスクリプション | `diag-settings-task` | **診断設定を有効化する** |
| `Reader and Data Access` | リソースグループ | `diag-settings-task` | Storage の `listKeys` を呼ぶ |
| `Contributor` | リソースグループ | `scaling-task` | フォワーダーをスケールする |
| `Container Apps Jobs Contributor` | リソースグループ | `deployer-task` | ジョブをデプロイする |

サブスクリプション全体に効くのは上 2 つだけで、残りは
コントロールプレーンのリソースグループに限定されます。

自分の権限が足りているかは次で確認できます。

```bash
az role assignment list --all \
  --assignee "$(az ad signed-in-user show --query id -o tsv)" \
  --include-inherited --include-groups \
  --query '[].{role:roleDefinitionName, scope:scope}' -o table
```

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

Datadog のキー (`scripts/00-env.sh`) は [1-5 の (4)](#4-キーを環境変数ファイルに入れる) で
済んでいます。ここでは Azure 側の設定ファイルを用意します。

```bash
cd "$(git rev-parse --show-toplevel)/datadog/logs"
cp -n terraform/terraform.tfvars.example terraform/terraform.tfvars
```

`.gitignore` 済みなのでコミットされません。
中身は Lab 2 で埋めます。

> **OIDC の issuer / subject を入れる欄はありません。**
> ログ収集にアプリ登録が要らないからです ([第 0 章 0-2](00-overview.md))。
> メトリクス教材から来た人は探してしまうところなので、先に書いておきます。

`scripts/00-env.sh` には、キー以外に次の 2 つがあります。
どちらも既定のままで Lab 1〜4 を完走できます。

| 変数 | 既定値 | 用途 |
| --- | --- | --- |
| `DD_LOGS_INDEX` | `main` | 除外フィルタや保持期間を操作する対象 (Lab 4) |
| `DD_NOTIFY` | 空 | モニターの通知先。空なら画面でのみ確認する (Lab 4) |

> [!NOTE]
> `scripts/_common.sh` は `00-env.sh` があれば自動で読み込みます。
> ただし現在のシェルに環境変数を残したい場合は手で `source` してください。

---

## 1-9. チェックリスト

### Lab 1 を始めるために必要なもの

次が全部 ✅ なら [Lab 1](03-lab1-http-intake.md) に進めます。

- [ ] `curl --version` と `jq --version` が通る
- [ ] Datadog の左メニューに **Logs** がある
      (開いて「Discover Datadog Log Management」が出るのは新規 org の正常な状態)
- [ ] [1-5 の (1)](#1-api-キーを作る) で API キーを**新しく発行した**
- [ ] `scripts/00-env.sh` をコピーして `DD_SITE` と `DD_API_KEY` を埋めた
      (**`xxxx...` のままになっていないこと**)
- [ ] `source scripts/00-env.sh` を実行した

動作確認:

```bash
./scripts/dd-send-log.sh simple
```

`[HTTP 202]` が返れば成功です。
`404` ならホスト名、`403` ならキーかサイトを疑ってください。
`雛形のダミー値のままです` と出たら `00-env.sh` を書き換えてください。

### Lab 2 以降を始めるために必要なもの

- [ ] `terraform version` と `az version` が通る
- [ ] `az extension add --name containerapp` を実行した
- [ ] `az login` 済みで、`az account show` が目的のサブスクリプションを指している
- [ ] [1-6](#1-6-azure-側に必要な権限-lab-2-以降) の権限がある
- [ ] [1-5 の (2)](#2-アプリケーションキーを作る) でアプリケーションキーを発行し、
      10 個のスコープを付けて `DD_APP_KEY` を埋めた
- [ ] `./scripts/dd-search-logs.sh recent` が 403 にならず結果を表示する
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
