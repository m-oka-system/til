# 第 2 章 ログの構造を理解する

> ゴール: Datadog の「予約属性」と Azure リソースログの「生の形」を突き合わせて、
> この 2 つの間を埋めるのがパイプラインの仕事だと理解する。

---

## 2-1. メトリクスとログのデータモデルの違い

メトリクスは**固定された 4 つ組**です。

```text
(名前, タグ, 時刻, 数値)

azure.keyvault_vaults.service_api_hit
  {resource_group:rg-ddstudy-datadog, name:kv-xxx}
  2026-12-10T04:05:00Z
  42
```

形が決まっているので、Datadog は何も考えずに受け取れます。
メトリクス教材に「パース」や「属性」の話が出てこなかったのはこのためです。

ログは**半構造化で可変長**です。

```text
?????

"203.0.113.10 - - [10/Dec/2026:04:05:06] \"GET / HTTP/1.1\" 200 1234"
{"time":"...","operationName":"SecretList","properties":{...}}
"ERROR: connection refused"
```

同じ「ログ」でも中身の形がまったく違います。だから次の概念が必要になります。

| 概念 | 何のためにあるか |
| --- | --- |
| **パース** | 文字列を構造化データに分解する |
| **属性** | 分解した結果を名前付きで保持する |
| **予約属性** | Datadog の UI が特別に扱う名前を決めておく |
| **ファセット** | 属性を検索・集計に使えるようにする |
| **パイプライン** | 上記を取り込み時に自動で行う仕組み |

**ログの難しさの 8 割はここに由来します。** 転送経路より、この部分です。

---

## 2-2. Datadog の 6 つの予約属性

Datadog は特定の名前の属性を**特別扱い**します。これが予約属性です。

| 予約属性 | 送信時のキー名 | UI のどこに効くか |
| --- | --- | --- |
| `status` | `status` | **ログの色**。error なら赤、warn なら黄、info なら灰 |
| `service` | `service` | **Service 一覧**。APM のトレースとの紐付け |
| `host` | **`hostname`** | **Host 一覧**。インフラ側のメトリクスとの紐付け |
| `source` | **`ddsource`** | **どの integration pipeline を当てるか** |
| `message` | `message` | **本文**。全文検索の対象 |
| `trace_id` | `trace_id` | APM のトレースへのジャンプ |

> [!IMPORTANT]
> **送信時のキー名が属性名と違うものがあります。**
>
> ```text
> host   を設定したい → hostname というキーで送る
> source を設定したい → ddsource というキーで送る
> tags   を設定したい → ddtags というキーで送る (カンマ区切りの key:value)
> ```
>
> `host` や `source` というキーで送っても予約属性にはならず、
> ただの普通の属性になります。
> Lab 1 の手順 5 で実際にこの失敗を見ます。

### `ddsource` がいちばん重要

`status` が色を決める、`service` が一覧に出る ―― これは見た目の話です。
`ddsource` はもっと根本的な働きをします。

```text
ddsource: "azure.keyvault"
    ↓
Datadog が「Azure Key Vault のログだ」と判断する
    ↓
Azure 用の integration pipeline が自動で適用される
    ↓
resultType → status、resourceId → service、properties のネストを剥がす
    ↓
検索・集計できる形になる
```

**`ddsource` が間違っていると、整形が一切されません。**
ログ自体は届いているのに status も service も空で、属性がネストしたまま ――
という状態になります。

Lab 1 の手順 6 で、わざと `ddsource` を付けずに Azure 形式の JSON を送り、
この「素の状態」を見ます。

---

## 2-3. 標準属性と命名規約

予約属性の 6 つ以外は自由に名前を付けられますが、
Datadog は**推奨する命名規約**を持っています。これが標準属性です。

| プレフィックス | 用途 | 代表的な属性 |
| --- | --- | --- |
| `http.*` | HTTP リクエスト | `http.method` `http.status_code` `http.url` `http.useragent` |
| `network.*` | ネットワーク | `network.client.ip` `network.bytes_read` |
| `usr.*` | ユーザー | `usr.id` `usr.name` `usr.email` |
| `error.*` | エラー | `error.kind` `error.message` `error.stack` |
| `db.*` | データベース | `db.instance` `db.statement` |
| `dns.*` | DNS | `dns.question.name` |
| `evt.*` | イベント | `evt.name` `evt.outcome` |
| `duration` | 所要時間 (ナノ秒) | ― |

### なぜ標準属性に寄せるのか

自分で勝手な名前を付けても動きます。
では、わざわざ `ScStatus` を `http.status_code` に移す意味は何でしょうか。

1. **既製のダッシュボードとモニターがそのまま使える**。
   Datadog が提供する HTTP 系のダッシュボードは `http.status_code` を前提に作られています
1. **異なるソースのログを同じ言葉で検索できる**。
   Azure の `ScStatus`、nginx の `status`、アプリの `statusCode` を
   すべて `http.status_code` に寄せれば、`@http.status_code:500` で横断検索できます
1. **後から来た人が読める**。`ScStatus` が何かを調べなくて済みます

2 番目が本質です。**Lab 3 の手順 7 でこれを体感します。**

---

## 2-4. インデックス / パイプライン / プロセッサ / ファセット

ログが Datadog に入ってから検索できるようになるまでの道筋は 1 本道です。

```mermaid
flowchart TD
    A["ログが届く<br/>(Intake)"] --> B{"ddsource で<br/>パイプラインを選ぶ"}
    B --> C["パイプライン<br/>(integration または自作)"]
    C --> D["プロセッサが順番に走る<br/>grok / remapper など"]
    D --> E{"除外フィルタ<br/>に一致するか"}
    E -->|一致| F["インデックスしない<br/>⚠ 取り込み課金は発生"]
    E -->|一致しない| G["インデックスに入る<br/>(保持期間つき)"]
    G --> H["ファセットがあれば<br/>検索・集計できる"]
    F --> I["Live Tail には出る<br/>検索には出ない"]

    style C fill:#dbeafe,stroke:#3b82f6,color:#1e3a5f
    style F fill:#fee2e2,stroke:#ef4444,color:#7f1d1d
    style G fill:#dcfce7,stroke:#22c55e,color:#14532d
```

各段の役割を整理します。

| 段 | 名前 | 役割 | 設定場所 |
| --- | --- | --- | --- |
| 1 | **パイプライン** | 条件に一致するログを処理する箱 | Logs → Pipelines |
| 2 | **プロセッサ** | パイプラインの中で 1 つの変換を行う | 同上 |
| 3 | **除外フィルタ** | インデックスに入れないログを決める | Logs → Indexes |
| 4 | **インデックス** | 検索できる形で保管する。保持期間を持つ | 同上 |
| 5 | **ファセット** | 属性を検索・集計に使えるようにする | Log Explorer |

> [!IMPORTANT]
> **パイプラインは取り込み時に 1 回だけ走ります。**
>
> これがログでいちばん重要な性質です。
>
> プロセッサを後から直しても、**すでに届いたログは直りません**。
> メトリクスのタグのように後から付け替えることはできません。
>
> つまり:
>
> - 本番にログを流す**前に**形を決めておく必要があります
> - 設定を間違えた期間のログは、検索しにくい形で残り続けます
> - 直した効果は「これから届くログ」にしか出ません
>
> Lab 3 の冒頭でこれを最初に伝えます。

### ファセットがないと何もできない

属性が存在していても、**ファセットとして定義されていないと**
絞り込みの候補に出ず、集計の `group by` にも使えません。

```text
ファセットなし: @operationName:SecretList  ← 検索はできる (全文検索扱い)
                 操作ごとの件数を集計        ← できない

ファセットあり: 左メニューに候補として出る
                 group by @operationName    ← できる
                 ダッシュボードのグラフ化     ← できる
```

Lab 3 の手順 5 でファセットを作ります。

---

## 2-5. Azure リソースログの生の形

ここからが Azure 固有の話です。

Azure のリソースログには**共通スキーマ**があり、
`Part A` (全サービス共通) と `Part B` (サービス固有) に分かれています。

Key Vault の AuditEvent の実物はこうなっています。

```json
{
  "records": [
    {
      "time": "2026-12-10T04:05:06.7890123Z",
      "resourceId": "/SUBSCRIPTIONS/00000000-.../RESOURCEGROUPS/RG-DDLOGS-DATADOG-LOGS/PROVIDERS/MICROSOFT.KEYVAULT/VAULTS/KV-DDLOGS-ABC123",
      "operationName": "SecretList",
      "category": "AuditEvent",
      "resultType": "Success",
      "resultSignature": "OK",
      "durationMs": 12,
      "callerIpAddress": "203.0.113.10",
      "correlationId": "11111111-2222-3333-4444-555555555555",
      "identity": {
        "claim": {
          "appid": "99999999-8888-7777-6666-555555555555"
        }
      },
      "level": "Information",
      "location": "japaneast",
      "properties": {
        "id": "https://kv-ddlogs-abc123.vault.azure.net/secrets",
        "clientInfo": "AZURECLI/2.60.0",
        "requestUri": "https://kv-ddlogs-abc123.vault.azure.net/secrets?api-version=7.4",
        "httpStatusCode": 200
      }
    }
  ]
}
```

気付いてほしい点が 4 つあります。

| # | 気付き | 意味 |
| --- | --- | --- |
| 1 | **`records[]` でラップされている** | Storage や Event Hub に出力したときの形。1 つの blob に複数レコードが入る |
| 2 | **`resourceId` が大文字** | Azure の仕様。属性の完全一致検索が空振りする原因になる |
| 3 | **`properties` の中がサービス固有** | これが `Part B`。Key Vault と Web App で中身が完全に違う |
| 4 | **Datadog の予約属性名が 1 つもない** | `status` も `service` も `message` もない |

4 番目が核心です。**このままでは Datadog でまともに使えません。**

---

## 2-6. 生の形と予約属性のギャップ

Azure が出す名前と、Datadog が期待する名前を突き合わせます。

| Azure のフィールド | Datadog の予約属性 | 変換に必要なプロセッサ |
| --- | --- | --- |
| `time` | `timestamp` | date remapper |
| `resultType` (`Success` / `Failure`) | `status` | **status remapper** |
| `resourceId` | `service` / `host` / リソース系のタグ | service remapper + 属性抽出 |
| `operationName` | 本文の代わり | message remapper |
| `category` | (タグとして使う) | category processor |
| `callerIpAddress` | `network.client.ip` | attribute remapper |
| `durationMs` | `duration` | attribute remapper (単位変換も) |
| `properties.httpStatusCode` | `http.status_code` | attribute remapper |
| `properties.requestUri` | `http.url` | attribute remapper |
| `properties.clientInfo` | `http.useragent` | attribute remapper |

> [!IMPORTANT]
> **このギャップを埋めるのが Azure integration pipeline です。**
>
> Datadog は Azure のログを認識すると、既製のパイプラインを自動で適用して
> この変換のほとんどを行います。だから本物のログは「それっぽい形」で届きます。
>
> **整形しているのは転送の仕組みではなく、Datadog 側のパイプラインです。**
> この区別が付いていないと、ログが思った形で入らないときに
> Azure 側を疑って時間を無駄にします。
>
> Lab 1 の手順 6 で `ddsource` なしの「素の状態」を見てから Lab 2 に進むので、
> この違いが体感できるようになっています。

ただし既製のパイプラインが全部やってくれるわけではありません。
`properties` 配下はサービスごとに違うので、**取りこぼしが出ます**。
そこを自作のパイプラインで埋めるのが Lab 3 の作業です。

---

## 2-7. ログ 1 件の大きさとコストの暗算

ログは GB 課金なので、**量を見積もる習慣**が必須です。
ここで暗算の型を渡します。

### 1 レコードの目安

| ログの種類 | 1 レコードの大きさ |
| --- | --- |
| Key Vault AuditEvent | 1〜2 KB |
| AppServiceHTTPLogs | 0.5〜1 KB |
| アプリの 1 行ログ | 0.1〜0.5 KB |
| スタックトレース付きのエラー | 2〜10 KB |

### 計算式

```text
1 日の取り込み量 = 1 件の大きさ x 秒あたりの件数 x 86,400
```

### 具体例

| ケース | 計算 | 1 日 | 1 か月 |
| --- | --- | --- | --- |
| この教材の Lab (30 件) | 2 KB x 30 | **60 KB** | ― |
| 静かな Key Vault (1 件/分) | 2 KB x 1,440 | 約 3 MB | 約 90 MB |
| Web App 10 req/s | 1 KB x 10 x 86,400 | 約 **860 MB** | 約 26 GB |
| Web App 100 req/s | 1 KB x 100 x 86,400 | 約 **8.6 GB** | 約 **258 GB** |
| Web App 1,000 req/s | 1 KB x 1,000 x 86,400 | 約 **86 GB** | 約 **2.6 TB** |

> [!WARNING]
> **この表の下 2 行が「ログの事故」の正体です。**
>
> 診断設定を 1 つチェックするだけの操作で、月 258 GB の取り込みが始まります。
> 画面上は何も違いが見えません。気付くのは請求書を見たときです。
>
> メトリクスではこういうことは起きません。
> Key Vault が 1 個なら、アクセスが 1,000 倍になってもメトリクスは 1 個分です。
> **量がリソースの使われ方に比例する**のがログの特徴です。

### 2 本の課金軸をもう一度

| 課金軸 | 単位 | 何に比例するか | 減らす方法 |
| --- | --- | --- | --- |
| **取り込み (Ingest)** | GB | 届いた全量 | Azure 側で出さない |
| **インデックス (Index)** | イベント件数 x 保持期間 | インデックスした分 | 除外 / サンプリング / 保持期間 |

> [!IMPORTANT]
> **「Ingest を半分にする施策」と「Index を半分にする施策」は別物です。**
>
> Datadog の除外フィルタは Index しか下げません。Ingest は下がりません。
> 取り込み量を本当に減らすには、Azure 側の診断設定とタグフィルタを
> 見直すしかありません。
>
> Lab 4 の手順 5 で、止める手段を効果の大きい順に整理します。

具体的な単価は変動するので書きません。
[Datadog の価格ページ](https://www.datadoghq.com/pricing/) で確認してください。

---

## 2-8. この章の確認クイズ

1. `status` 属性を設定しないと、ログは Datadog でどう見えますか？
1. `host` を設定したいとき、送信時のキー名は何にしますか？
1. パイプラインの設定を直しました。1 時間前に届いたログは直りますか？
1. Azure リソースログで「サービス固有の情報」はどのフィールドに入りますか？
1. `records[]` という配列でラップされているのは、どの転送先に送ったときですか？
1. Ingest 量を半分にする施策と、Index 件数を半分にする施策は同じですか？
1. 1 KB のログが 100 req/s で出ているとき、1 日の取り込み量はおよそ何 GB ですか？

<details>
<summary>答え</summary>

1. 灰色の `info` 相当として表示されます。エラーなのに目立たず、
   Error Tracking の対象にもなりません。
1. `hostname` です。`host` というキーで送っても予約属性にはならず、
   ただの普通の属性になります。`source` も同様で `ddsource` が正解です。
1. 直りません。パイプラインは取り込み時に 1 回だけ走り、
   過去のログには遡及しません。これがログでいちばん重要な性質です。
1. `properties` です。共通スキーマの `Part B` にあたり、
   Key Vault と Web App で中身がまったく違います。
1. Storage Account や Event Hub に出力したときです。
   1 つの blob やイベントに複数のレコードをまとめるためにラップされます。
1. 同じではありません。除外フィルタやサンプリング、保持期間の短縮は
   Index しか下げません。Ingest を下げるには Azure 側で
   出す量そのものを減らすしかありません。
1. 約 8.6 GB です (1 KB x 100 x 86,400 = 8,640,000 KB)。
   月では約 258 GB になります。

</details>

---

前 ← [第 1 章 事前準備](01-prerequisites.md) ／
次 → [Lab 1: HTTP Logs Intake でログを 1 本送る](03-lab1-http-intake.md)
