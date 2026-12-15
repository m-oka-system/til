# Lab 3: パイプラインでログを使える形にする

> ゴール: 届いたログを「検索できる」「集計できる」形に整える。
> integration pipeline が何をしているかを読み、足りない分を自分で足す。
>
> 前提: [Lab 2](04-lab2-forwarding.md) で Key Vault のログが届いていること。
>
> 所要時間: 40 分

---

## この Lab で学ぶ一番大事なこと

**手順に入る前に、これだけは先に読んでください。**

> [!IMPORTANT]
> **パイプラインは取り込み時に 1 回だけ走ります。**
>
> プロセッサを後から直しても、**すでに届いたログは直りません**。
> メトリクスのタグのように後から付け替えることはできません。
>
> ```text
> 10:00  ログが届く → そのときのパイプラインで処理 → 保管
> 10:30  パイプラインを直す
> 10:31  10:00 のログを見る → 直っていない
> 10:35  新しいログが届く → 直ったパイプラインで処理 → 保管
> ```
>
> この性質から 3 つの実務的な結論が出ます。
>
> 1. **本番にログを流す前に形を決める。** 後から直せないので、設計が先
> 1. **設定を間違えた期間のログは、検索しにくい形で残り続ける**
> 1. **直した効果の確認には、新しいログを流す必要がある**

この Lab で何かを直したら、必ず `gen-keyvault-audit.sh` で
新しいログを流して確認してください。

---

## 手順 1. 既製の Azure パイプラインを読む

Lab 2 で届いたログは、`status` も `service` も埋まっていました。
Lab 1 の「素の状態」とは明らかに違います。それをやっているのが
**integration pipeline** です。中身を見ます。

```bash
cd "$(git rev-parse --show-toplevel)/datadog/logs"
./scripts/dd-pipeline-show.sh
```

```text
=== パイプライン一覧 ===

  実行順に並んでいます。上から順に filter に一致するログを処理します。

  有効  既製  プロセッサ 8 個  Azure
      filter : source:azure*
      id     : AbCdEf1234567890
  ...
```

Azure のものを詳しく見ます。

```bash
./scripts/dd-pipeline-show.sh azure
```

```text
■ Azure
  id     : AbCdEf1234567890
  filter : source:azure*
  有効   : はい
  プロセッサ (8 個):

    1. [date-remapper] Define time as the official date of the log
         入力: time
    2. [status-remapper] Define level, resultType as the official status
         入力: level, resultType
    3. [attribute-remapper] Map callerIpAddress to network.client.ip
         入力: callerIpAddress
         出力: network.client.ip
    ...
```

> [!NOTE]
> **「見つかりません」と出た場合**
>
> integration pipeline は「そのソースのログが初めて届いたとき」に
> 自動で追加されます。まだ Azure のログが 1 件も届いていない場合、
> パイプラインは存在しません。Lab 2 を完了してから再実行してください。

### GUI でも見る

Datadog UI → **Logs** → **Configuration** → **Pipelines**

CLI と同じものが見えます。GUI の方がプロセッサの編集はしやすいですが、
「どの source にどのプロセッサが何個当たっているか」の全体像は CLI が見やすいです。

### 「既製」は編集できない

一覧の「既製」は Datadog が用意した読み取り専用のパイプラインです。
直接は編集できません。

足りない処理は **自作のパイプラインを後ろに足して**補います。
これが手順 3 からの作業です。

---

## 手順 2. プロセッサの種類を押さえる

パイプラインの中身はプロセッサの並びです。主要なものを押さえます。

| プロセッサ | やること | 入力 → 出力の例 |
| --- | --- | --- |
| **grok parser** | 文字列を分解して属性にする | `"GET /api 200"` → `{method:"GET", path:"/api", status:200}` |
| **attribute remapper** | 属性を別の名前に移す | `callerIpAddress` → `network.client.ip` |
| **status remapper** | 属性の値から `status` を決める | `resultType:"Failure"` → `status:"error"` |
| **service remapper** | 属性の値から `service` を決める | `resourceId` → `service:"kv-ddlogs-abc123"` |
| **date remapper** | 属性を `timestamp` として使う | `time` → ログの公式な時刻 |
| **message remapper** | 属性を本文として使う | `operationName` → 一覧に表示される本文 |
| **category processor** | 条件に応じて分類用の属性を足す | `status_code:404` → `category:"client_error"` |
| **lookup processor** | 値の対応表で別の値に変換する | `appid` → アプリ名 |

### attribute remapper がいちばん使う

Azure のログで繰り返し必要になるのが attribute remapper です。
役割は 2 つあります。

```text
① ネストを剥がす
   properties.httpStatusCode  →  http.status_code

② 標準属性に寄せる
   ScStatus                   →  http.status_code
   CIp                        →  network.client.ip
```

②の価値は[第 2 章 2-3](02-log-anatomy.md) で説明しましたが、
手順 7 で実際に体感します。

---

## 手順 3. `properties` のネストを剥がす

### 何が問題なのか

Lab 2 で届いたログの属性を見てください。

```bash
./scripts/dd-search-logs.sh detail | jq '.attributes | keys'
```

GUI なら Log Explorer でログを 1 件開いて属性ツリーを展開します。
`properties` の中がこうなっているはずです。

```text
@properties.httpStatusCode  : 200
@properties.clientInfo      : AZURECLI/2.60.0
@properties.requestUri      : https://kv-ddlogs-abc123.vault.azure.net/secrets?api-version=7.4
@properties.id              : https://kv-ddlogs-abc123.vault.azure.net/secrets
```

既製のパイプラインは共通スキーマ (`Part A`) の変換はしてくれますが、
**`properties` の中 (`Part B`) はサービスごとに違うので取りこぼします**。

このままでも検索はできますが、問題が 2 つあります。

1. `@properties.httpStatusCode` という長い名前を毎回打つことになる
1. 他のソースのログと**名前が揃わない**ので横断検索ができない

### 自作パイプラインを作る

Datadog UI → **Logs** → **Configuration** → **Pipelines** → **+ New Pipeline**

| 項目 | 値 |
| --- | --- |
| Name | `Azure Key Vault (self-made)` |
| Filter | `source:azure* @category:AuditEvent` |

> [!NOTE]
> Filter の `@category:AuditEvent` の部分は、手順 1 で確認した
> 実際の属性名に合わせてください。パイプライン適用後の属性名は
> integration pipeline の実装に依存します。
> Lab 2 の手順 7 でメモした値を使います。

作ったパイプラインに attribute remapper を追加します。

| # | プロセッサ | 入力 (Source) | 出力 (Target) | 備考 |
| --- | --- | --- | --- | --- |
| 1 | attribute remapper | `properties.httpStatusCode` | `http.status_code` | 整数のまま |
| 2 | attribute remapper | `properties.clientInfo` | `http.useragent` | ― |
| 3 | attribute remapper | `properties.requestUri` | `http.url` | ― |
| 4 | attribute remapper | `identity.claim.appid` | `usr.id` | 呼び出し元のアプリ |

各プロセッサで **Preserve source attribute** のチェックを外すと、
元の属性が消えて移動になります。残すと両方に存在します。

> [!NOTE]
> **残すか消すかの判断**
>
> | 選択 | 長所 | 短所 |
> | --- | --- | --- |
> | 残す (preserve) | 元の形も見られる。移行期に安全 | 属性が増え、ログ 1 件が大きくなる |
> | 消す (move) | すっきりする。取り込み量がわずかに減る | 元の形を確認できなくなる |
>
> 学習中は**残す**方が分かりやすいです。
> 本番で量が気になるなら消します。

### 順序を確認する

```bash
./scripts/dd-pipeline-show.sh order
```

```text
=== パイプラインの実行順 ===

  既製   Azure
  自作   Azure Key Vault (self-made)
```

> [!IMPORTANT]
> **自作パイプラインは integration pipeline の「後ろ」に置きます。**
>
> 前に置くと、既製のプロセッサが期待する属性がまだ無い状態で走ってしまい、
> 整形が噛み合いません。
>
> GUI では Logs → Pipelines の一覧でドラッグして並べ替えます。

### 効果を確認する

**パイプラインは過去に遡及しません。** 新しいログを流します。

```bash
./scripts/gen-keyvault-audit.sh 5
# 2〜5 分待つ
./scripts/dd-search-logs.sh recent 15
```

Log Explorer で新しいログを 1 件開き、
`@http.status_code` が存在することを確認してください。

---

## 手順 4. status と service を正しくする

### 失敗ログを作る

まず「失敗したログ」を発生させます。

```bash
./scripts/gen-keyvault-audit.sh denied 10
```

```text
=== 失敗する AuditEvent を発生させます ===

  叩く API (すべて意図的に失敗させます):
    az keyvault secret show (存在しない名前)  -> 403 / 404
    curl (Authorization ヘッダなし)           -> 401 x 2

  ⚠ 失敗したリクエストでも AuditEvent は記録されます。
```

> [!IMPORTANT]
> **失敗しても AuditEvent は記録されます。**
>
> これは重要な性質です。「誰が何を拒否されたか」が監視できるからこそ、
> 不正アクセスの試行や権限設定のミスを検知できます。
>
> `terraform/main.tf` は自分自身に `Key Vault Reader` だけを付けています。
> Reader は一覧 (`list`) は許可しますが中身の読み取り (`show`) は許可しないので、
> **ロールを変えずに成功と失敗の両方を作れます**。

### status が正しいか確認する

2〜5 分待って Log Explorer を見ます。

```bash
./scripts/dd-search-logs.sh recent 15
```

```text
=== 結果 (新しい順・最大 25 件) ===
  2026-12-10T05:10:33.123Z  [ERROR]  kv-ddlogs-abc123  SecretGet
  2026-12-10T05:10:31.987Z  [INFO]   kv-ddlogs-abc123  SecretList
```

`[ERROR]` と `[INFO]` が分かれていれば、
既製の status remapper が `resultType` を解釈できています。

### 分かれていない場合

既製のパイプラインが `resultType` を拾っていないか、
値の形が想定と違う可能性があります。自作パイプラインに status remapper を足します。

Datadog UI → 自作パイプライン → **+ Add Processor** → **Status Remapper**

| 項目 | 値 |
| --- | --- |
| Set status from | `resultType` |

status の解釈は**値の完全一致ではなく、先頭文字の前方一致**です
(大文字小文字を区別しない)。完全な表は [第 9 章 9-7](99-reference.md) にあります。

> [!WARNING]
> **`Success` / `Failure` もこの規則で変換されます。意図とずれます。**
>
> | `resultType` | 先頭 | 実際の status |
> | --- | --- | --- |
> | `Success` | ― | **OK** (`Success` は明示的に OK へ) |
> | `Failure` | `f` | **emerg** (error より上の最高深刻度) |
>
> `Failure` が `error` ではなく **`emerg`** になります。
> 「解釈されない」のではなく「意図より重く解釈される」のが問題です。
>
> emerg のままでよければ何もしなくて構いません。
> `error` に揃えたい場合は **category processor** で先に変換します。
>
> | 条件 | 出力する属性 |
> | --- | --- |
> | `@resultType:Failure` | `log_status: error` |
> | `@resultType:Success` | `log_status: info` |
>
> そのうえで status remapper の入力を `log_status` にします。
>
> 手順 1 で既製のパイプラインを読んだとき、
> status-remapper の入力に `resultType` が入っていたかを確認してください。
> 入っていれば Datadog 側が先に処理しているので、見え方が変わります。

### service を確認する

`service` には何が入っているでしょうか。

既製のパイプラインは `resourceId` から service を導出しますが、
**粒度が実務に合わないことがあります**。

| 導出のされ方 | 粒度 | 向いている場面 |
| --- | --- | --- |
| リソース名 (`kv-ddlogs-abc123`) | リソースごと | リソース単位で追いたいとき |
| リソース種別 (`azure.keyvault`) | 種別ごと | 種別横断で見たいとき |

変えたい場合は自作パイプラインに **Service Remapper** を足します。
実務では「アプリケーション単位」にしたいことが多く、
その場合は Azure のタグ (`app:payment` など) から導出します。

---

## 手順 5. ファセットと saved view を作る

### ファセットがないと何ができないか

```text
ファセットなし
  @operationName:SecretList で検索   → できる (全文検索扱い)
  操作ごとの件数を集計                → できない
  ダッシュボードでグラフ化            → できない
  左メニューに候補として表示           → されない

ファセットあり
  上記すべてできる
```

集計や可視化には**ファセットが必須**です。

### ファセットを作る

Log Explorer でログを 1 件開き、属性名の横の歯車アイコン →
**Create facet**。または左メニューの **+ Add** から。

この教材で作るべきファセット:

| 属性 | 種類 | 用途 |
| --- | --- | --- |
| `@operationName` | Facet (文字列) | 操作ごとの件数。どこに量を使っているかが分かる |
| `@resultType` | Facet (文字列) | 成功 / 失敗の内訳 |
| `@category` | Facet (文字列) | ログカテゴリごとの内訳 |
| `@network.client.ip` | Facet (文字列) | 呼び出し元の分布 |
| `@durationMs` | **Measure (数値)** | 所要時間の平均・パーセンタイル |

> [!IMPORTANT]
> **Facet と Measure の違い**
>
> | | Facet | Measure |
> | --- | --- | --- |
> | 対象 | 文字列・カテゴリ値 | **数値** |
> | できること | 絞り込み、グループ化、件数 | **平均・最大・パーセンタイル**、範囲検索 |
> | 例 | `@operationName` | `@durationMs` `@http.status_code` |
>
> 数値の属性を Facet にしてしまうと、平均やパーセンタイルが取れません。
> `@durationMs` は必ず **Measure** にしてください。

### 集計を試す

```bash
./scripts/dd-search-logs.sh count '*' 60 @operationName
```

```text
=== 件数の内訳 ===
  クエリ   : *
  期間     : 直近 60 分
  グループ : @operationName

  SecretList       : 15 件
  KeyList          : 15 件
  CertificateList  : 15 件
  VaultGet         : 15 件
  SecretGet        : 10 件
```

**ファセットを作る前はこれが動きません。** 作った後だけ動きます。

> [!NOTE]
> この「操作ごとの件数」が Lab 4 のコスト章で効いてきます。
> どの操作がログの大半を占めているかが分かれば、
> 「それを除外すれば量が何割減るか」が計算できます。

### saved view に保存する

毎回同じクエリを打つのは無駄なので保存します。

Log Explorer で検索条件と表示列を整えた状態で、
左上の **Saved Views** → **Save as new view**。

保存しておくと便利なビュー:

| 名前 | クエリ | 用途 |
| --- | --- | --- |
| `[Lab] Key Vault すべて` | Key Vault 名 | 全体を見る |
| `[Lab] Key Vault 失敗のみ` | `@resultType:Failure` | 問題の確認 |
| `[Lab] 操作の内訳` | 上記 + `@operationName` でグループ化 | 量の分析 |

第 8 章で削除します。

---

## 手順 6. 形の違う 2 種類目のログを足す

**ここから Lab 3 の後半です。** 1 種類しか扱っていないと
「パイプラインなんて要るのか」で終わってしまうので、
まったく形の違うログを足します。

### Web App を作る

```bash
cd terraform
mv lab3-webapp.tf.disabled lab3-webapp.tf
terraform apply
```

| 作られるもの | 課金 |
| --- | --- |
| App Service Plan (F1 = Free) | **無料** |
| Linux Web App | プランに含まれる |

> [!NOTE]
> アプリコードはデプロイしません。Azure の既定ページが返るだけですが、
> `AppServiceHTTPLogs` はそれでもきちんと記録されます。

診断設定はまた**コントロールプレーンが自動で付けます**。
Web App にも `dd_log_forward = "true"` タグが付いているからです。

```bash
cd ..
./scripts/az-forward-preview.sh
# → 2 件になっていることを確認
```

数分〜十数分待って、診断設定が付いたことを確認します。

```bash
./scripts/az-diag-settings.sh list
```

### HTTP ログを発生させる

```bash
./scripts/gen-webapp-logs.sh 30
```

```text
  内訳 (ステータスコードを散らすため 3 種類を順番に叩きます):
    GET /                      -> 200 (既定ページ)
    GET /no-such-page-xxxx     -> 404
    GET /?lab=logs&n=<連番>     -> 200 (クエリ文字列あり)
```

### 形の違いを見る

待ってから、2 種類のログを並べて見てください。

```text
■ Key Vault AuditEvent (監査ログ型)

  time             2026-12-10T05:10:31Z
  resourceId       /SUBSCRIPTIONS/.../VAULTS/KV-DDLOGS-ABC123
  operationName    SecretList
  category         AuditEvent
  resultType       Success
  durationMs       12
  callerIpAddress  203.0.113.10
  properties.httpStatusCode  200
  properties.clientInfo      AZURECLI/2.60.0


■ AppServiceHTTPLogs (アクセスログ型)

  time             2026-12-10T05:12:04Z
  CsMethod         GET
  CsUriStem        /no-such-page-5
  CsUriQuery       -
  ScStatus         404
  ScSubStatus      0
  TimeTaken        3
  CIp              203.0.113.10
  UserAgent        curl/8.4.0
  Result           Success     ← ⚠ HTTP は 404 なのに Success
  CsHost           app-ddlogs-abc123.azurewebsites.net
```

> [!IMPORTANT]
> **`Result: Success` と `ScStatus: 404` が同時に出ているのに注目してください。**
>
> `Result` は「App Service がリクエストの処理を完了できたか」で、
> `ScStatus` は「HTTP として何を返したか」です。
> **404 を返すこと自体は App Service にとって正常な処理**なので
> `Result` は `Success` になります。
>
> ここで `Result` を status にマッピングすると、
> **404 や 500 が全部 info として扱われます**。
> 「エラーが出ているのにアラートが鳴らない」の典型的な原因です。
>
> HTTP ログでは `ScStatus` を見なければなりません。

### source で分岐していることを確認する

```bash
./scripts/dd-pipeline-show.sh
```

Key Vault のログと Web App のログは **source が違う**ので、
当たるパイプラインも違います。

```text
filter: source:azure.keyvault    → Key Vault 用のプロセッサ
filter: source:azure.app_service → App Service 用のプロセッサ
```

実際の `source` の値は Lab 2 手順 7 で確認したものを使ってください。

---

## 手順 7. 2 種類を同じ言葉で検索できるようにする

**ここが Lab 3 の目的地です。**

### 何が困っているのか

いま、こうなっています。

```text
Key Vault の失敗を探す : @properties.httpStatusCode:>=400
Web App の失敗を探す   : @ScStatus:>=400

→ 2 回検索しないといけない
→ ダッシュボードのウィジェットも 2 つ必要
→ モニターも 2 つ必要
```

### 標準属性に寄せる

Web App 用の自作パイプラインを作り、標準属性にリマップします。

Datadog UI → **+ New Pipeline**

| 項目 | 値 |
| --- | --- |
| Name | `Azure App Service (self-made)` |
| Filter | `source:azure* @category:AppServiceHTTPLogs` |

| # | プロセッサ | 入力 | 出力 |
| --- | --- | --- | --- |
| 1 | attribute remapper | `CsMethod` | `http.method` |
| 2 | attribute remapper | `ScStatus` | `http.status_code` |
| 3 | attribute remapper | `CsUriStem` | `http.url_details.path` |
| 4 | attribute remapper | `CsUriQuery` | `http.url_details.queryString` |
| 5 | attribute remapper | `UserAgent` | `http.useragent` |
| 6 | attribute remapper | `CIp` | `network.client.ip` |
| 7 | attribute remapper | `TimeTaken` | `duration` |
| 8 | **status remapper** | `ScStatus` | ― |

8 番目が重要です。`Result` ではなく **`ScStatus` から status を決めます**。

> [!NOTE]
> **status remapper に HTTP ステータスコードを渡すと**
>
> Datadog は HTTP ステータスコードを解釈できます。
>
> | ステータスコード | status |
> | --- | --- |
> | 2xx / 3xx | `info` |
> | 4xx | `warn` |
> | 5xx | `error` |
>
> これで「500 が出たら赤」が自動的に実現します。

### 横断検索ができるようになる

Key Vault 側も手順 3 で `properties.httpStatusCode` → `http.status_code` に
リマップしてあるので、両方が揃いました。

新しいログを流してから試します。

```bash
./scripts/gen-keyvault-audit.sh denied 5
./scripts/gen-webapp-logs.sh 30
# 待つ
```

```bash
# Key Vault と Web App の両方のエラーが 1 回の検索で出る
./scripts/dd-search-logs.sh query '@http.status_code:>=400' 60
```

```text
=== 結果 (新しい順・最大 25 件) ===
  2026-12-10T05:20:11.000Z  [WARN]   app-ddlogs-abc123  GET /no-such-page-5
  2026-12-10T05:20:08.000Z  [ERROR]  kv-ddlogs-abc123   SecretGet
```

**これが標準属性に寄せる価値です。**

| 寄せる前 | 寄せた後 |
| --- | --- |
| 検索を 2 回 | **1 回** |
| ダッシュボードのウィジェット 2 つ | **1 つ** |
| モニター 2 つ | **1 つ** |
| 既製の HTTP ダッシュボードは動かない | **動く** |

### おまけ: 既製のダッシュボードを見る

Datadog UI → **Dashboards** → **Dashboards List** で `Azure` を検索すると、
Datadog が用意した Azure 系のダッシュボードが見つかります。

標準属性に寄せておくと、こうした既製品がそのまま動くようになります。

---

## 手順 8. 振り返り

### パイプライン設計 = 検索性とコストの設計

この Lab でやったことを整理します。

```text
① 既製のパイプラインを読んだ
     → 整形は Datadog 側の仕事だと確認した

② properties のネストを剥がした
     → 長い属性名を打たなくて済むようになった

③ status と service を正しくした
     → エラーが赤くなり、Error Tracking が効くようになった

④ ファセットを作った
     → 集計と可視化ができるようになった

⑤ 形の違う 2 種類目を足した
     → 標準属性に寄せる価値が分かった
```

### 2 つの落とし穴の復習

| 落とし穴 | なぜ危険か |
| --- | --- |
| **パイプラインは遡及しない** | 間違えた期間のログは直らない。だから設計が先 |
| **`Result` を status にすると 404 が info になる** | エラーが目立たず、アラートも鳴らない |

### 実務での順番

```text
1. ログを流す前に「何で検索したいか」を決める
2. それに必要な属性名を標準属性から選ぶ
3. パイプラインを作る
4. 少量のログで検証する
5. 本番の量を流す
```

4 番を飛ばして 5 番に行くと、「間違った形の大量のログ」が残ります。
しかも取り込み課金は発生済みです。

### コストへの橋渡し

手順 5 で作った「操作ごとの件数」の集計を見てください。

```bash
./scripts/dd-search-logs.sh count '*' 60 @operationName
```

ここで「どの操作がログの大半を占めているか」が分かります。
**それが Lab 4 で「何を除外するか」を決める材料になります。**

---

## Lab 3 の確認クイズ

1. パイプラインを直したら、過去のログも直りますか？
1. 自作パイプラインを integration pipeline の前に置くと何が起きますか？
1. ファセットを作らないと何ができませんか？
1. `@durationMs` を Facet ではなく Measure にすべき理由は何ですか？
1. AppServiceHTTPLogs の `Result` を status にマッピングしてはいけない理由は何ですか？
1. `properties` 配下の値をそのまま使うのと、標準属性に寄せるのとで何が違いますか？

<details>
<summary>答え</summary>

1. 直りません。パイプラインは取り込み時に 1 回だけ走り、過去には遡及しません。
   直した効果を確認するには新しいログを流す必要があります。
1. 既製のプロセッサが期待する属性がまだ無い状態で自作のプロセッサが走るため、
   整形が噛み合いません。原則として後ろに置きます。
1. 集計 (グループ化、件数の内訳)、ダッシュボードでのグラフ化、
   左メニューでの候補表示ができません。検索自体は全文検索として可能です。
1. Measure は数値専用で、平均・最大・パーセンタイルが取れます。
   Facet にすると文字列として扱われ、これらの集計ができません。
1. `Result` は「App Service が処理を完了できたか」で、
   404 を返すこと自体は正常な処理なので `Success` になります。
   これを status にすると 404 や 500 が全部 info になり、
   エラーが目立たずアラートも鳴りません。`ScStatus` を使います。
1. ① 属性名が長くなる ② 他のソースのログと名前が揃わないので横断検索できない
   ③ 既製のダッシュボードやモニターが動かない。
   標準属性に寄せると 1 回の検索で複数ソースを横断できます。

</details>

---

前 ← [Lab 2: Azure の本物のログを Datadog に流す](04-lab2-forwarding.md) ／
次 → [Lab 4: ログの監視とコストを制御する](06-lab4-monitor-cost.md)
