# Lab 4: ダッシュボードとモニターを作る

> ゴール: 集めたメトリクスを「見える」「気づける」状態にする。
> クラウドメトリクス特有のアラート設計の罠も押さえる。
>
> 前提: [Lab 3](05-lab3-scope.md) で収集を `reset` した状態に戻していること
>
> 所要時間: 30 分

---

## 4-1. まず既製のダッシュボードを見る

Datadog は Azure インテグレーションを有効にすると、
**既製のダッシュボード (out-of-the-box dashboard)** を自動で用意します。

1. 左メニュー **Dashboards** → **Dashboard List**
1. 検索欄に `Azure` と入力
1. **`Azure Overview`** を開く

さらに、サービス別のダッシュボードもあります。

- `Azure Key Vault`
- `Azure Storage`
- `Azure App Services`
- `Azure App Service Plan`

自分の Key Vault や Web App のデータが入っているはずです。
空のグラフが多い場合は、画面上部のテンプレート変数 (`$subscription` など) を
自分のサブスクリプションに合わせてください。

> **既製ダッシュボードの読み方のコツ**
>
> グラフのタイトルの横の 🔗 や、グラフをクリック → `View in Metrics Explorer` で
> **そのグラフが使っているクエリをそのまま見られます**。
> 「このグラフはどう作っているのか」を学ぶ最短ルートです。
> 自分でダッシュボードを作る前に、既製品のクエリを 2〜3 個読んでみてください。

---

## 4-2. 自分のダッシュボードを作る (GUI)

Key Vault の健康状態をまとめた小さなダッシュボードを作ります。

全体の流れはこうです。

```text
1. ダッシュボードを作る
2. テンプレート変数を 2 つ作る   ← ウィジェットより先
3. ウィジェットを 4 つ追加する
4. 変数が効いているか確認する
```

### 手順 1. ダッシュボードと変数を作る

1. **Dashboards** → **New Dashboard**
1. 名前を `Azure Study - Key Vault` にする
1. 上部の **`+ Add Variable`** から、変数を 2 つ追加する

| Name | Tag | Default Value |
| --- | --- | --- |
| `env` | `env` | `study` |
| `resource_group` | `resource_group` | `rg-ddstudy-datadog` |

> **なぜウィジェットより先に作るのか**
>
> このあとのウィジェットのクエリが `$env` / `$resource_group` を参照します。
> 変数が存在しないと参照できないので、先に作っておきます。
>
> 逆に言うと、**テンプレート変数は「追加しただけ」では何も効きません。**
> クエリが `$変数名` を参照して初めて効きます。
> プルダウンを動かしても表示が変わらない場合、原因はほぼこれです。

### 手順 2. ウィジェットを 4 つ追加する

以下、4 つとも**クエリの全文**を載せます。
ウィジェットの編集画面は [Lab 1 の Metrics Explorer](03-lab1-keyvault.md) と同じ構造なので、
全文を次のように分解して各欄に入れてください。

```text
avg : azure.keyvault_vaults.service_api_latency { $env,$resource_group } by { name }
 │                   │                                     │                    │
集計欄           メトリクス欄                            from 欄           sum by 欄
```

`from` 欄には **`$env,$resource_group` とそのまま入力**します。
`by {…}` が無いクエリは、`sum by` 欄を空 (everything) のままにします。

> **カンマは AND です** ([Lab 1 の「絞り込みの書き方」](03-lab1-keyvault.md))。
> `env:study` かつ `resource_group:rg-ddstudy-datadog` の両方を満たす
> リソースだけが対象になります。
> 変数を `*` にすると、そのタグでは絞り込まれません。

#### ウィジェット 1: API コール数 (Timeseries)

```text
sum:azure.keyvault_vaults.service_api_hit{$env,$resource_group}
```

| 項目 | 値 |
| --- | --- |
| ウィジェットの種類 | **Timeseries** |
| 表示 | `Bars` |
| タイトル | `Key Vault API コール数` |

> `service_api_hit` は**カウント系**のメトリクスなので、棒グラフ (`Bars`) が合います。
> 他のドキュメントで見かける `.as_count()` は、このメトリクスには**不要**です
> (理由は 4-5 の「罠 3」)。

#### ウィジェット 2: 可用性 (Timeseries)

```text
avg:azure.keyvault_vaults.availability{$env,$resource_group}
```

| 項目 | 値 |
| --- | --- |
| ウィジェットの種類 | **Timeseries** |
| 表示 | `Lines` |
| タイトル | `Key Vault 可用性 (%)` |

> 可用性は「率」なので `.as_count()` は**付けません**。
> 正常なら `100` の直線になります。

#### ウィジェット 3: レイテンシ (Timeseries)

```text
avg:azure.keyvault_vaults.service_api_latency{$env,$resource_group} by {name}
```

| 項目 | 値 |
| --- | --- |
| ウィジェットの種類 | **Timeseries** |
| `sum by` 欄 | `name` |
| 表示 | `Lines` |
| タイトル | `Key Vault API レイテンシ (ms)` |

> `by {name}` を付けておくと、Key Vault を増やしたときに
> 自動で線が分かれます。1 個しかなくても付けておくのが実務的です。

#### ウィジェット 4: ステータスコードの内訳 (Top List)

```text
sum:azure.keyvault_vaults.service_api_result{$env,$resource_group} by {statuscode}
```

| 項目 | 値 |
| --- | --- |
| ウィジェットの種類 | **Top List** |
| `sum by` 欄 | `statuscode` |
| **集計方法 (aggregator)** | **`avg` → `sum` に変更する** |
| タイトル | `API 結果の内訳` |

> **集計方法の変更を忘れないでください。** Top List は時間軸を 1 つの数値に畳むとき、
> **既定で `avg` (平均)** を使います。カウント系のメトリクスでこれをやると、
> `0.41` のような意味の取りにくい小数が表示されます。
>
> ```text
> avg → 0.41   (24 回 ÷ 58 点 = 1 点あたりの平均)
> sum → 24     (期間内の合計)   ← 内訳として見たいのはこちら
> ```
>
> 設定はウィジェット編集画面のクエリ行にあります。
> 詳しくは 4-5 の「罠 3」を参照してください。
>
> **タグ名は `statuscode` です。`status_code` ではありません。**
> Azure 由来のタグはアンダースコアが入らないものがあり、ここはよく間違えます。
> 間違えると系列が 1 本も出ずに悩むことになります。
> 同じ要領で使えるタグが他にもあります。
>
> | タグ | 値の例 |
> | --- | --- |
> | `statuscode` | `200` / `401` / `404` |
> | `statuscodeclass` | `2xx` / `4xx` |
> | `activityname` | `secretget` / `vaultget` / `keylist` / `authentication` |
>
> `activityname` で分割すると「どの操作が何回呼ばれたか」が見えます。
>
> **`401` や `404` が出ていても正常です。**
> `gen-keyvault-traffic.sh` は存在しないシークレットの取得も試すので、
> その分が `404` として記録されます。
> 「エラーがグラフに出ること」を体験するのも狙いのうちです。

1. 右上の **Save** をクリック

### 手順 3. 変数が効いているか確認する

4 つのクエリは最終的にこうなっているはずです。

```text
sum:azure.keyvault_vaults.service_api_hit{$env,$resource_group}
avg:azure.keyvault_vaults.availability{$env,$resource_group}
avg:azure.keyvault_vaults.service_api_latency{$env,$resource_group} by {name}
sum:azure.keyvault_vaults.service_api_result{$env,$resource_group} by {statuscode}
```

画面上部の **`resource_group` のプルダウンを `*` に変えて**ください。

| プルダウン | 期待される表示 |
| --- | --- |
| `rg-ddstudy-datadog` | 自分の Key Vault 1 個分の値 |
| `*` | **サブスクリプション内の他の Key Vault も合算され、値が増える** |

値が変われば、変数がクエリに効いています。
**まったく変わらない場合は、クエリの `from` 欄が `$env,$resource_group` に
なっていません。** ハードコードした `resource_group:…` のままでないか確認してください。

> 共有サブスクリプションでは、この差がはっきり出ます。
> この教材の検証環境では、`*` にすると Key Vault が 3 個分
> (自分の 1 個 + 他案件の 2 個) に増えました。
>
> 専用サブスクリプションなら値は変わりません。
> その場合は `env` のほうを存在しない値にすると空になるので、そちらで確認できます。

**ここで [Lab 2](04-lab2-paas.md) の「Azure のタグが Datadog のタグになる」が効いてきます。**
Terraform で `env = "study"` と書いたことが、そのままダッシュボードの
絞り込み条件になりました。**Azure 側のタグ設計が、Datadog の操作性を決めます。**

---

## 4-3. モニター (アラート) を作る

### 作るもの: Key Vault の可用性低下を検知する

#### GUI の手順

1. 左メニュー **Monitors** → **New Monitor**
1. **Metric** を選ぶ
1. 設定する

| 項目 | 値 | 理由 |
| --- | --- | --- |
| **Define the metric** | `avg` of `azure.keyvault_vaults.availability` | |
| from | `resource_group:rg-ddstudy-datadog` | **`*` にすると他案件の Key Vault も監視対象になる** |
| **Evaluation** | `avg` over the **last 15 minutes** | **クラウドメトリクスは遅れて届く。5 分だと誤報が出る** |
| **Alert threshold** | `< 99` | |
| **Warning threshold** | `< 100` | |
| **Notify if data is missing** | **オフ (または 1 時間以上)** | データが疎なので、オンにすると誤報の山になる |
| **Monitor name** | `[Azure] Key Vault の可用性が低下しています` | |
| **Message** | 下記参照 | |

メッセージの例:

```text
{{#is_alert}}
Key Vault の可用性が {{value}}% に低下しています。

対象: {{name.name}}
リソースグループ: {{resource_group.name}}
サブスクリプション: {{subscription_name.name}}

確認手順:
1. Azure Portal で該当 Key Vault のメトリクスを確認
2. azure.keyvault_vaults.service_api_result を statuscode で分けて失敗の種類を見る
3. ネットワーク ACL / RBAC の変更履歴を確認
{{/is_alert}}

{{#is_recovery}}
可用性が回復しました ({{value}}%)。
{{/is_recovery}}
```

1. **Save**

#### CLI で作る

同じモニターを API で作るスクリプトを用意しています。

```bash
cd "$(git rev-parse --show-toplevel)/datadog/metrics"
source scripts/00-env.sh

# 作成されるモニターの内容を確認してから作る
./scripts/dd-create-monitor.sh
```

送信される JSON を読んでみてください。
GUI の各項目と `query` / `options` のフィールドが対応しているのがわかります。

```json
{
  "name": "[Azure] Key Vault の可用性が低下しています",
  "type": "metric alert",
  "query": "avg(last_15m):avg:azure.keyvault_vaults.availability{resource_group:rg-ddstudy-datadog} by {name} < 99",
  "options": {
    "thresholds": { "critical": 99, "warning": 100 },
    "notify_no_data": false,
    "new_group_delay": 300,
    "renotify_interval": 0
  }
}
```

`query` の読み方:

```text
avg(last_15m) : avg:azure.keyvault_vaults.availability{resource_group:rg-ddstudy-datadog} by {name} < 99
```

| 部分 | 役割 |
| --- | --- |
| `avg(last_15m)` | 評価ウィンドウ。クラウドメトリクスの遅延を吸収するため 15 分 |
| `avg:azure.keyvault_vaults.availability` | メトリクスと集計方法 |
| `{resource_group:rg-ddstudy-datadog}` | **対象をこの Lab のリソースグループに限定する** |
| `by {name}` | Key Vault ごとに分割して個別に評価する |
| `< 99` | critical のしきい値 |

> **スコープを `{*}` にしてはいけません。** 共有サブスクリプションでは
> 他案件の Key Vault も同じメトリクス名で届くので、
> それらが劣化しただけでこの学習用モニターが鳴ってしまいます。
> `dd-create-monitor.sh` は `terraform output` からリソースグループ名を解決して、
> 自動的にこのスコープを埋めます。

### 通知先を決める

**ここを設定しないと、アラートはどこにも飛びません。**
Datadog のモニターは、**通知文 (message) の中に書いた `@` メンション**を
宛先として解釈します。宛先を 1 つも書かなければ、状態が変わっても
Monitors 画面と Event Explorer に記録されるだけです。

| 書き方 | 宛先 |
| --- | --- |
| `@your-name@example.com` | メール |
| `@slack-alerts` | Slack (インテグレーション設定済みの場合) |
| (何も書かない) | **通知なし。画面でのみ確認** |

> **先頭の `@` を忘れないでください。** ここが一番ハマります。
>
> ```text
> ❌ your-name@example.com      → ただの本文。どこにも届かない
> ✅ @your-name@example.com     → メールで届く
> ```
>
> `@` を書き忘れても**エラーにはなりません**。モニターは正常に作成され、
> 画面上も問題なく見えるのに、通知だけが飛ばない状態になります。
> アラートが鳴ったのにメールが来ないときは、まずここを疑ってください。
>
> (教材のスクリプトは `DD_NOTIFY` に `@` が無ければ自動で補います)

教材のスクリプトでは、`scripts/00-env.sh` の `DD_NOTIFY` に書いた値が
通知文の末尾に差し込まれます。

```bash
# scripts/00-env.sh
export DD_NOTIFY="@your-name@example.com"
```

設定されているかは、スクリプトの実行時に表示されます。

```text
モニターのスコープ: {resource_group:rg-ddstudy-datadog}
通知先            : @your-name@example.com
```

> 学習だけなら空のままでも構いませんが、
> **アラートが届くところまで体験したいなら自分のメールアドレスを入れてください。**
> 次の 4-4 で実際に鳴らします。

---

## 4-4. アラートを実際に鳴らしてみる

モニターは「作って終わり」にすると、**本当に鳴るのか分からないまま**になります。
ここでは意図的に異常を起こして、検知 → 通知 → 復旧までを一周します。

### なぜ可用性モニターでは体験できないのか

4-3 で作った `availability < 99` は、**Azure 側の障害でしか発火しません。**
自分で起こせないので、体験には使えません。

代わりに **4xx エラーの監視**を使います。これなら「失敗する呼び出し」を
自分で出せるので、確実に鳴らせます。実務でも
「クライアントの資格情報が切れた」「参照先のシークレット名を間違えた」は
頻出の事故なので、題材としても実用的です。

### 手順 1. 4xx 監視モニターを作る

#### CLI で作る場合

```bash
cd "$(git rev-parse --show-toplevel)/datadog/metrics"
source scripts/00-env.sh
./scripts/dd-create-monitor.sh errors
```

#### GUI で作る場合

**Monitors** → **New Monitor** → **Metric** を選び、次を設定します。

| 項目 | 値 | 理由 |
| --- | --- | --- |
| **Define the metric** | `sum` of `azure.keyvault_vaults.service_api_result` | |
| from | `resource_group:rg-ddstudy-datadog`, `statuscodeclass:4xx` | `401` / `403` / `404` をまとめて拾う |
| sum by | `name` | Key Vault ごとに個別に評価する |
| **Evaluate the** | **`sum`** over the **last 15 minutes** | **カウント系なので合計で見る** (4-5 の罠 3) |
| **Alert threshold** | `> 10` | 単発の失敗では鳴らさず、継続的な失敗だけを拾う |
| **Warning threshold** | `> 1` | |
| **Notify if data is missing** | **オフ** | 下記参照 |
| **Monitor name** | `[Azure] Key Vault に 4xx エラーが出ています` | |

できあがるクエリはこれです。

```text
sum(last_15m):sum:azure.keyvault_vaults.service_api_result{resource_group:rg-ddstudy-datadog,statuscodeclass:4xx} by {name} > 10
```

メッセージの例:

```text
{{#is_alert}}
Key Vault への呼び出しが {{value}} 件失敗しています (4xx)。

対象: {{name.name}}

よくある原因:
  - 401: クライアントの資格情報の期限切れ / 設定ミス
  - 403: RBAC ロールの割り当て漏れ
  - 404: 参照しているシークレット名の間違い

statuscode タグで内訳を見てください。
{{/is_alert}}

{{#is_recovery}}
4xx が収まりました。
{{/is_recovery}}

@your-name@example.com
```

> **作成直後は `No Data` と表示されますが、異常ではありません。**
> 初回の評価がまだ走っておらず、さらに `new_group_delay: 300` で
> 新しいグループの評価を 5 分遅らせているためです (4-5 の罠 4)。
> 4xx が届けば自動的に `OK` か `ALERT` に変わります。
>
> `notify_no_data` を**オフ**にしているのは、
> エラーが 1 件も起きていない平常時に「データなし」で鳴らさないためです。

### 手順 2. わざとエラーを出す

```bash
./scripts/gen-keyvault-errors.sh
```

2 種類の失敗を出します。**どちらも読み取りの失敗なので、
Key Vault の中身は一切変わりません。**

| 出すもの | やり方 | 実務での対応物 |
| --- | --- | --- |
| **401** | 認証ヘッダなしでデータプレーン API を叩く | 資格情報の期限切れ / 設定ミス |
| **404** | 存在しないシークレット名を取得する | 参照先を間違えているアプリ |

既定で 401 を 60 件、404 を 30 件出します。しきい値 `> 10` を十分に超えます。

### 手順 3. 検知されるまで待つ

```bash
# 2〜10 分後: Datadog に 4xx が届いたか
./scripts/dd-check-metrics.sh query \
  'sum:azure.keyvault_vaults.service_api_result{resource_group:rg-ddstudy-datadog,statuscodeclass:4xx}'
```

`age_min` が 1 桁で値が入っていれば届いています。
そこからさらに数分で、モニターが `OK` → `ALERT` に変わります。

| 画面 | 見えるもの |
| --- | --- |
| **Monitors** → 対象モニター | ステータスが赤 (`ALERT`) に変わる |
| 同画面の **History** | いつ状態が変わったかの帯グラフ |
| **Events** (Event Explorer) | 発火イベントの本文 (通知文と同じもの) |
| メール (`DD_NOTIFY` 設定時) | 件名 `[Triggered] [Azure] Key Vault に 4xx エラー…` |

ダッシュボードの「API 結果の内訳」でも、`401` と `404` が増えているはずです。

> **検知までの合計時間はだいたい 5〜20 分です。**
> Azure Monitor の集計遅延 (数分) + Datadog のポーリング (約 2 分) +
> 評価ウィンドウ (15 分) が積み上がります。
> **クラウドメトリクスの監視は「即時」ではない**ことを、ここで体感してください。

### 手順 4. 復旧を確認する

エラーを出すのをやめるだけです。何もしなくて構いません。

15 分の評価ウィンドウから 4xx が抜けると合計が 0 に戻り、
モニターが `ALERT` → `OK` に変わります。
`DD_NOTIFY` を設定していれば `[Recovered]` のメールが届きます。

> **復旧通知が来るのは `{{#is_recovery}}` を通知文に書いているからです。**
> これが無いと「鳴りっぱなしで、直ったかどうか分からない」モニターになります。

### 手順 5. 後片付け

学習用モニターを残しておくと、以後エラーのたびに鳴ります。
不要なら削除してください。削除コマンドはモニター作成時に表示されています。

```text
URL     : https://app.<DD_SITE>/monitors/<ID>
削除する : curl -sS -X DELETE "https://api.<DD_SITE>/api/v1/monitor/<ID>" \
             -H "DD-API-KEY: ${DD_API_KEY}" -H "DD-APPLICATION-KEY: ${DD_APP_KEY}"
```

---

## 4-5. クラウドメトリクスのアラート設計の罠

ここは実務で必ず踏むので、先に知っておいてください。

### 罠 1: 評価ウィンドウが短すぎる

```text
❌ avg(last_5m)   → メトリクスの到着遅延で「データなし」や誤報が出る
✅ avg(last_15m)  → 最低これくらい。遅延を吸収できる
```

Datadog のポーリングは約 2 分間隔、Azure Monitor 側の集計遅延も数分あります。
**5 分窓はクラウドインテグレーションには短すぎます。**

### 罠 2: `notify_no_data` を安易にオンにする

`service_api_hit` のように「操作がないと値が出ない」メトリクスで
「データなし通知」をオンにすると、**夜間や週末に毎回アラートが鳴ります**。

| メトリクスの性質 | `notify_no_data` |
| --- | --- |
| 常に値が出る (`availability`、`cpu_percentage`、`count`) | オンにしてよい。ただし `no_data_timeframe` は 60 分以上 |
| 操作があるときだけ出る (`service_api_hit`、`requests`) | **オフにする** |
| 1 時間粒度 (`used_capacity`) | **オフにする**。または 3 時間以上 |

### 罠 3: 集計方法 (avg / sum) を意識していない

Top List や Query Value のように**時間軸を 1 つの数値に畳む**ウィジェットは、
既定で **`avg` (平均)** を使います。
カウント系のメトリクスでこれをやると、意味の取りにくい小数が出ます。

4-2 のウィジェット 4 がまさにこれです。
直近 1 時間に Key Vault の API が 24 回成功していたとき、

```text
avg → 0.41   (24 ÷ 58 点 = 1 点あたりの平均)
sum → 24     (期間内の合計)   ← 「内訳」として見たいのはこちら
```

| メトリクスの性質 | 畳むときの集計 |
| --- | --- |
| カウント系 (`service_api_hit` / `service_api_result` / `requests`) | **`sum`** |
| 率・割合 (`availability` / `cpu_percentage`) | `avg` |
| 存在確認 (`count`) | `avg` または `max` |

> **`.rollup(sum, N)` で合計を出そうとしないでください。**
> バケットの境界が時間窓とずれるため、端が欠けます。
> 1 時間の表示範囲に `rollup(sum, 3600)` を当てたところ、
> 本来 24 のはずが 3 になりました。
> 畳む集計は**ウィジェット側の設定**で指定するのが正解です。

#### `.as_count()` は Azure インテグレーションでは不要

他のドキュメントでよく見る `.as_count()` は、**この教材では出番がありません。**

`service_api_hit` と `service_api_result` は、Datadog 側に
**`type: count` / `unit: item`** として登録済みです。
すでにカウントとして扱われているので、`.as_count()` を付けても付けなくても
**同じ値**になります (実測で確認済み)。

```bash
# メトリクスの型を確認する
curl -sS -H "DD-API-KEY: ${DD_API_KEY}" -H "DD-APPLICATION-KEY: ${DD_APP_KEY}" \
  "https://api.${DD_SITE}/api/v1/metrics/azure.keyvault_vaults.service_api_hit" \
  | jq '{type, unit}'
```

```json
{ "type": "count", "unit": "item" }
```

`.as_count()` が効くのは、DogStatsD のカウンターのように
**レート型で送られているメトリクス**です。
他のデータソースを扱うときのために覚えておく価値はありますが、
**Azure インテグレーションで踏む罠ではありません。**
ここで効くレバーは、上で見た**集計方法**のほうです。

### 罠 4: 新しいリソースで即アラートが鳴る

`by {name}` で分割していると、新しいリソースが見つかった瞬間に
「データ不足」で発火することがあります。
**`new_group_delay` (新しいグループの評価を遅らせる秒数) を 300 秒程度**
設定しておくと防げます。

---

## 4-6. 応用: リソースの消失を検知する

`azure.*.count` は Datadog 独自のメトリクスなので、
**「リソースが消えた」ことの検知に使えます**。

```text
query: avg(last_15m):avg:azure.keyvault_vaults.count{resource_group:rg-ddstudy-datadog} < 1
```

このモニターは、

- Key Vault が誰かに削除された
- `Monitoring Reader` のロール割り当てが外された
- インテグレーションの設定が壊れた

のいずれでも発火します。
つまり **「監視そのものが壊れたこと」を監視できる**わけです。
地味ですが、実務では非常に重要なモニターです。

> この性質を体感したい場合は、[Lab 3](05-lab3-scope.md) の
> `./scripts/dd-azure-scope.sh narrow` を実行して Storage の収集を止め、
> `azure.storage_storageaccounts.count` が消えるのを観察してみてください
> (観察後は `reset` を忘れずに)。

---

## 4-7. 確認クイズ

1. Top List に `service_api_result` を出したら `0.41` と表示されました。
   何が起きていて、どう直しますか？
1. 評価ウィンドウを 5 分にすると、なぜ誤報が出やすいのですか？
1. `service_api_hit` のモニターで `notify_no_data` をオンにすべきでないのはなぜですか？
1. `azure.keyvault_vaults.count < 1` のモニターは、どんな事象を検知できますか？
1. Terraform で付けた Azure タグは、ダッシュボードでどう役立ちましたか？

<details>
<summary>答え</summary>

1. Top List が時間軸を畳むときの集計方法が既定の `avg` になっているためです。`0.41` は「合計 24 回 ÷ 58 点」の平均値です。ウィジェットの集計方法を `sum` に変えると、期間内の合計 `24` が表示されます。`.as_count()` を足しても直りません (このメトリクスは `type: count` で登録済みのため無効)。
1. Datadog のポーリング間隔 (約 2 分) と Azure Monitor の集計遅延 (数分) を足すと 5 分を超えることがあり、「データがない」と判定されてしまうからです。
1. `service_api_hit` は API コールがないと値が出ないメトリクスなので、アイドル時間に毎回「データなし」で発火してしまいます。
1. Key Vault 自体の削除、ロール割り当ての喪失、インテグレーション設定の破損。つまり「監視が壊れたこと」を検知できます。
1. テンプレート変数 (`env:study` など) として絞り込み条件に使えました。Azure 側のタグ設計がそのまま Datadog の操作性になります。

</details>

---

前 ← [Lab 3: 収集範囲とコスト](05-lab3-scope.md) ／
次 → [第 7 章 トラブルシューティング](07-troubleshooting.md)
