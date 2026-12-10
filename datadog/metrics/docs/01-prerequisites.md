# 第 1 章 事前準備

> ゴール: Lab 1 を始められる状態を作る。
> ここでつまずく人が一番多いので、1 つずつチェックしていきます。

---

## 1-1. 必要なもの一覧

| # | 必要なもの | 確認方法 |
| --- | --- | --- |
| 1 | Azure サブスクリプション | `az account show` |
| 2 | Azure 側の十分な権限 | 下の 1-3 を参照 |
| 3 | Datadog アカウント (無料トライアルで OK) | ブラウザでログインできること |
| 4 | Datadog 側の権限 | 下の 1-5 を参照 |
| 5 | CLI ツール: `terraform` / `az` / `jq` / `curl` | `--version` が通ること |

---

## 1-2. CLI ツールの用意

```bash
# macOS (Homebrew)
brew install terraform azure-cli jq

# 確認
terraform version   # 1.9 以上
az version          # 2.60 以上を推奨
jq --version
curl --version      # 7.76 以上 (--fail-with-body を使うため)
```

Azure にログインします。

```bash
az login
```

複数のサブスクリプションを持っている場合は、使うものを選びます。

```bash
# 一覧を見る
az account list --output table

# 使うサブスクリプションを選ぶ
az account set --subscription "<サブスクリプション名 または ID>"

# 確認: ここで出た id と tenantId を後で使う
az account show --query '{subscription:id, tenant:tenantId, user:user.name}' -o json
```

---

## 1-3. Azure 側に必要な権限

Terraform で作るものは 2 系統あり、それぞれ別の権限が必要です。

### (A) Azure リソース (Key Vault など) を作る + ロールを割り当てる

サブスクリプションに対して、次のどちらかが必要です。

- **所有者 (Owner)** ロール — これが一番簡単
- **共同作成者 (Contributor)** + **ユーザーアクセス管理者 (User Access Administrator)**

`Contributor` だけでは **ロール割り当てができません**。
Datadog 用アプリに `Monitoring Reader` を付ける操作が失敗します。

確認方法:

```bash
az role assignment list \
  --assignee "$(az ad signed-in-user show --query id -o tsv)" \
  --subscription "$(az account show --query id -o tsv)" \
  --query '[].{role:roleDefinitionName, scope:scope}' -o table
```

### (B) Entra ID のアプリ登録を作る

テナントに対して、次のどちらかが必要です。

- テナント設定で「ユーザーはアプリケーションを登録できる」が有効
  (既定では有効。組織で無効化されている場合がある)
- または **アプリケーション開発者 (Application Developer)** 以上のロール

確認方法:

```bash
# true なら誰でもアプリ登録を作れる
az rest --method GET \
  --url 'https://graph.microsoft.com/v1.0/policies/authorizationPolicy' \
  --query 'defaultUserRolePermissions.allowedToCreateApps'
```

> **権限がない場合**: 自分のテナント (無料の開発者テナントや個人サブスクリプション) で
> やるのが一番確実です。会社のテナントだと (B) が塞がれていることがよくあります。

---

## 1-4. Datadog アカウントの用意

[Datadog の無料トライアル](https://www.datadoghq.com/free-datadog-trial/) に登録します。

登録時に選んだ**サイト**を必ずメモしてください。後で CLI の設定に使います。

| ブラウザの URL | サイトの指定値 (`DD_SITE`) |
| --- | --- |
| `app.datadoghq.com` | `datadoghq.com` |
| `us3.datadoghq.com` | `us3.datadoghq.com` |
| `us5.datadoghq.com` | `us5.datadoghq.com` |
| `app.datadoghq.eu` | `datadoghq.eu` |
| `ap1.datadoghq.com` | `ap1.datadoghq.com` |
| `ap2.datadoghq.com` | `ap2.datadoghq.com` |

> **注意**: Secretless Auth は `us1-fed` / `us2-fed` (政府向けサイト) では使えません。
> また、Azure Government と Azure China (21Vianet 運営) のアプリ登録もサポート対象外です。
> 通常の商用 Azure + 商用 Datadog サイトなら問題ありません。

---

## 1-5. Datadog 側に必要な権限

Azure インテグレーションの設定を扱うには、次の 3 つの権限が必要です。

| 権限 | できること |
| --- | --- |
| `azure_configuration_read` | 設定を見る |
| `azure_configurations_manage` | 設定を追加・削除する |
| `azure_configuration_edit` | 設定を編集する |

いずれも既定で **Datadog Standard ロール**に含まれています。
自分で登録したトライアルアカウントなら、最初のユーザーは Admin なので問題ありません。

> この 3 つは 1-6 でアプリケーションキーに付けるスコープと同じ名前です。
> **自分が持っていない権限はスコープとしても選べない**ので、先にこちらを確認します。

---

## 1-6. Datadog の API キーとアプリケーションキーを発行する

CLI (Datadog API) を使う場合だけ必要です。GUI だけで進める場合は飛ばして構いません。

Datadog は **2 種類のキー**を使います。これは混同しやすいので整理します。

| キー | 意味 | 発行場所 |
| --- | --- | --- |
| **API キー** | 「どの組織にデータを送るか」を示す組織単位のキー | Organization Settings → **API Keys** |
| **アプリケーションキー** | 「誰として操作するか」を示すユーザー単位のキー。設定変更に必須 | Organization Settings → **Application Keys** |

### (1) API キーを作る

1. Datadog 左下 (または右下) のアカウントメニュー → **Organization Settings**
1. 左メニューの **API Keys** → `+ New Key`
1. 名前 (例: `azure-dev`) を入れて **Create Key**
1. 表示された値をコピーして控える

### (2) アプリケーションキーを作る

1. 左メニューの **Application Keys** → `+ New Key`
1. **Name** に名前を入れる (例: `azure-dev`)。空欄のままでは作成できません

   > ダイアログ上部に「Try a Personal Access Token instead」という案内が出ますが、
   > このカリキュラムでは**アプリケーションキーのまま進めてください**。
   > Personal Access Token は有効期限付きで、切れると Lab の途中で止まります。

1. **Select Scopes** を押す
1. スコープ選択画面で、検索ボックスを使って下表の 7 つにチェックを入れる
1. **Create Key** を押す
1. 表示されたキーの値をコピーして控える

> **重要**: ap2 や政府向けサイト、組織で One-Time Read が有効な場合、
> キーの値は**作成直後の 1 回しか表示されません**。必ずその場でコピーしてください。
> 控え忘れた場合は、作り直すのが早いです。

#### このカリキュラムで必要なスコープ

| スコープ | 用途 | 使う場面 |
| --- | --- | --- |
| `azure_configuration_read` | Azure インテグレーション設定の**参照** | `dd-azure-list.sh` (全 Lab) |
| `azure_configurations_manage` | 設定の**追加・削除** | `dd-azure-create.sh` / `dd-azure-delete.sh` |
| `azure_configuration_edit` | 設定の**編集** | `dd-azure-scope.sh` (Lab 3) |
| `metrics_read` | メトリック名の一覧取得 | `dd-check-metrics.sh` |
| `timeseries_query` | メトリックの値の取得 | `dd-check-metrics.sh` |
| `monitors_write` | モニターの**作成・削除** | `dd-create-monitor.sh` (Lab 4) |
| `monitors_read` | モニターの**一覧取得** | [第 8 章の後片付け](08-cleanup.md) |

> Azure 系は「追加・削除 (`manage`)」「編集 (`edit`)」「参照 (`read`)」が
> **別々の権限**に分かれています。3 つとも入れないと、どこかの Lab で 403 になります。
>
> **スコープを 1 つも選ばずに作成した場合**、キーは「スコープなし (unscoped)」となり、
> 作成したユーザーの権限をそのまま引き継ぎます。手早く済ませたいならそれでも動きますが、
> 最小権限の練習も兼ねて上の 7 つを選ぶことをおすすめします。
> なお、自分が持っていない権限はスコープとして選べません (1-5 を参照)。

#### ダッシュボードを API で操作する場合 (任意)

上の 7 つにダッシュボード系は含めていません。
[Lab 4](06-lab4-dashboard-monitor.md) のダッシュボードは **GUI で作る前提**だからです。

ダッシュボードを API から読み書きしたくなったら、次を追加します。

| スコープ | 用途 |
| --- | --- |
| `dashboards_read` | ダッシュボードの一覧取得・定義の取得 |
| `dashboards_write` | ダッシュボードの作成・更新・削除 |

スコープはキーを作り直さなくても、**Application Keys で対象のキーを開いて
後から追加・削除できます**。

> **影響範囲に注意してください。** この 2 つは「このダッシュボードだけ」のような
> 限定ができません。**組織内のすべてのダッシュボード**が対象になります。
> 他の人のダッシュボードがある組織では、必要なときだけ追加して、
> 済んだら外す運用が無難です。
>
> 入れ忘れたまま API を叩くと、こうなります。
>
> ```json
> {"errors":["Forbidden","Failed permission authorization checks"]}
> ```

### (3) キーを環境変数ファイルに入れる

コピーした値をファイルに入れます。

```bash
cd "$(git rev-parse --show-toplevel)/datadog/metrics"
cp scripts/00-env.sh.example scripts/00-env.sh
```

`scripts/00-env.sh` をエディタで開いて 3 行埋めます。

```bash
export DD_SITE="datadoghq.com"      # 1-4 で調べた値
export DD_API_KEY="（API キー）"
export DD_APP_KEY="（アプリケーションキー）"
```

読み込んで動作確認します。

```bash
source scripts/00-env.sh

./scripts/dd-azure-list.sh
```

Lab 1 をまだ実施していないこの時点では、次のように表示されれば**成功**です。

```text
Datadog にはまだ Azure インテグレーションが 1 つも登録されていません。
Lab 1 の「手順 4. Datadog に Azure を登録する」より前なら、これが正常な状態です。
```

> **なぜエラーではないのか**: Datadog の `GET /api/v1/integration/azure` は、
> Azure インテグレーションが 1 つも無いとき空配列 `[]` ではなく
> **400 と `Azure Integration not yet installed`** を返します。
> Datadog は認証を先に検証するので、**このメッセージが出た時点で
> API キーとアプリケーションキーの認証は通っています**。
> キーや `DD_SITE` が誤っていれば、この手前で `403 Forbidden` になります。

Lab 1 で登録を済ませた後に同じコマンドを実行すると、設定内容が JSON で表示されます。

<details>
<summary>エラーが出た場合</summary>

| 症状 | 原因と対処 |
| --- | --- |
| `403 Forbidden` / `{"errors":["Forbidden"]}` | キーが間違っているか、`DD_SITE` が実際のサイトと違う。URL を見直す |
| `{"errors":["Authentication error"]}` | アプリケーションキーを設定していない。API キーだけでは設定系 API は叩けない |
| 他のスクリプトだけ 403 になる | アプリケーションキーのスコープ不足。Application Keys でキーを開き、**Scopes** を編集して 1-6 の 7 つが入っているか確認する |
| `Could not resolve host: api.xxx` | `DD_SITE` の綴りミス。`https://` や `app.` を含めてはいけない |

</details>

---

## 1-7. 設定ファイルの雛形をコピーしておく

Terraform 側の設定ファイルも先にコピーしておきます。
**中身を埋めるのは Lab 1 の手順 1 で行います**
(Datadog UI から値を取ってくる必要があるため)。

```bash
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
```

`subscription_id` だけは今すぐ埋められます。

```bash
az account show --query id -o tsv
```

この値を `terraform/terraform.tfvars` の `subscription_id` に入れてください。

---

## 1-8. チェックリスト

次が全部 ✅ なら Lab 1 に進めます。

- [ ] `az account show` でサブスクリプションが表示される
- [ ] そのサブスクリプションで自分が Owner (または Contributor + User Access Administrator)
- [ ] アプリ登録を作る権限がある
- [ ] Datadog にログインでき、自分が Admin ロール
- [ ] `terraform version` が 1.9 以上
- [ ] (CLI を使う場合) `./scripts/dd-azure-list.sh` が `[]` を返す
- [ ] `terraform/terraform.tfvars` に `subscription_id` を書いた

---

前 ← [第 0 章 全体像](00-overview.md) ／
次 → [第 2 章 なぜパスワードが要らないのか](02-secretless-auth.md)
