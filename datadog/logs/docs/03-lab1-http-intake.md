# Lab 1: HTTP Logs Intake でログを 1 本送る

> ゴール: curl 1 本で Datadog にログを送り、Log Explorer に数秒で現れるのを見る。
> そのうえで予約属性を 1 つずつ変え、UI の見え方がどう変わるかを観察する。
>
> 前提: [第 1 章](01-prerequisites.md) で API キーを発行していること。
> Azure サブスクリプションは**不要**。課金もゼロ。
>
> 所要時間: 30 分 (待ち時間はほぼありません)

---

## この Lab で作るもの

```text
  あなたのローカル                            Datadog (SaaS)
 ┌────────────────┐                      ┌──────────────────────┐
 │                │                      │                      │
 │  curl          ├──────────────────────┼→ Intake              │
 │   + API キー    │  HTTPS POST          │    ↓                 │
 │                │  api/v2/logs         │  パイプライン          │
 └────────────────┘                      │    ↓                 │
                                          │  インデックス (main)  │
   Azure リソース: 0 個                    │    ↓                 │
   課金: ゼロ                              │  Log Explorer        │
   待ち時間: 数秒                           └──────────────────────┘
```

**Azure は 1 つも出てきません。** それがこの Lab の狙いです。

### なぜ Azure を飛ばして始めるのか

ログが届かないとき、原因は大きく 2 つに分かれます。

| 原因の種類 | 例 |
| --- | --- |
| **ログモデルの理解不足** | `ddsource` を付けていない、`hostname` を `host` と書いた |
| **Azure 側の設定ミス** | 診断設定が付いていない、タグフィルタが一致していない |

この 2 つを同時に相手にすると切り分けができません。
だから先に**下流 (Datadog 側) だけを単独で動かして**、
そこが正しく動くことを確認しておきます。

この Lab で使う `dd-send-log.sh` は、第 7 章の切り分けでも
「Datadog 側は生きているか」を確認する道具として再登場します。

---

## 手順 1. 環境変数を用意する

`scripts/00-env.sh` は [第 1 章 1-5 の (4)](01-prerequisites.md#4-キーを環境変数ファイルに入れる)
で作成して値を埋めてあります。読み込むだけです。

```bash
cd "$(git rev-parse --show-toplevel)/datadog/logs"
source scripts/00-env.sh
```

> [!WARNING]
> **ここで `cp scripts/00-env.sh.example scripts/00-env.sh` を実行しないでください。**
> 雛形で上書きされ、埋めたキーがダミーに戻ります。
> まだ作っていない場合だけ [第 1 章 1-5](01-prerequisites.md) に戻ってください。

確認します。

```bash
echo "site: ${DD_SITE}"
echo "key : ${DD_API_KEY:0:8}..."
```

> [!NOTE]
> **アプリケーションキー (`DD_APP_KEY`) は空のままで構いません。**
> Intake は API キーだけで通ります。
>
> ただし手順 3 で CLI の検索 (`dd-search-logs.sh`) を使う場合は必要です。
> GUI の Log Explorer で確認するだけなら不要です。

---

## 手順 2. 最小のログを 1 本送る

まず**生の curl を手で打ちます**。スクリプトは後で使います。
何が起きているかを自分の手で確かめるのが大事です。

```bash
curl -i -X POST "https://http-intake.logs.${DD_SITE}/api/v2/logs" \
  -H "Content-Type: application/json" \
  -H "DD-API-KEY: ${DD_API_KEY}" \
  -d '[
    {
      "ddsource": "til-lab",
      "service": "lab1-manual",
      "message": "はじめての手送りログ。Azure はまだ登場していない。"
    }
  ]'
```

### レスポンスを読む

```text
HTTP/2 202
content-type: application/json

{}
```

ここで 2 つ確認してください。

| 確認点 | 意味 |
| --- | --- |
| **`202` (200 ではない)** | 「受け取った」だけで、まだインデックスしていない |
| **ボディが空の `{}`** | ログの ID などは返らない。送った側は追跡できない |

> [!IMPORTANT]
> **`202` は「受け取った」でしかありません。**
>
> この後パイプラインと除外フィルタを通るので、
> **`202` が返っても検索に出ないことがあります**。
> Lab 4 で除外フィルタを設定すると、まさにその状態になります。
>
> 「送信は成功したのに見つからない」は正常な挙動としてあり得る、
> と覚えておいてください。第 7 章の切り分けで効きます。

### ホスト名に注目

```text
✅ https://http-intake.logs.datadoghq.com/api/v2/logs
❌ https://api.datadoghq.com/api/v2/logs          ← 404 になる
```

ログの送信先だけホストが違います。
[第 1 章 1-5](01-prerequisites.md) で触れたとおり、ここは事故の定番です。

### スクリプトでも同じことができる

```bash
./scripts/dd-send-log.sh simple
```

以降はスクリプトを使います。

---

## 手順 3. Log Explorer で探す

### GUI で確認する

1. Datadog UI → **Logs** → **Explorer**
1. 検索窓に `source:til-lab` と入力
1. 右上の時間範囲を **Past 15 Minutes** にする

数秒で出てきます。**メトリクスの「最大 10 分待ち」とは体験が違います。**

> [!NOTE]
> **まだ「Discover Datadog Log Management」の紹介ページが出る場合**
>
> 手順 2 のログが届いていれば、画面を再読み込みすると Explorer に切り替わります。
> 切り替わらないときは **Get Started** を押してオンボーディングを進めてください
> (送信方法を選ぶ画面の指示には従わなくて構いません。もう curl で送ってあります)。
>
> 出てこない場合は時間範囲を広げてみてください。
> ローカルの時計がずれていると、送ったログが過去や未来に飛ぶことがあります。

### CLI で確認する

```bash
./scripts/dd-search-logs.sh query 'source:til-lab'
```

```text
=== 検索条件 ===
  クエリ   : source:til-lab
  期間     : 2026-12-10T04:00:00Z 〜 now (直近 15 分)

=== 結果 (新しい順・最大 25 件) ===
  2026-12-15T04:50:39.718Z  [INFO]  lab1-manual  はじめての手送りログ。Azure はまだ登場していない。

  件数: 1
```

`[INFO]` の部分が `status` です。
送信した JSON に `status` は入れていませんが、**Datadog が既定値 `info` を補います**。

> [!NOTE]
> **「設定しなくても info になる」ことがログ運用の落とし穴です。**
>
> エラーを表すログに `status` を付け忘れても、`info` として静かに通ります。
> 画面上は正常に見えるので、気付くのは「障害が起きたのにアラートが鳴らなかった」ときです。
>
> 次の手順で `status` を明示的に振って、見え方の違いを確認します。

---

## 手順 4. 予約属性を 1 つずつ変えて観察する

```bash
./scripts/dd-send-log.sh attrs
```

6 本のログが送られます。
**Logs → Log Explorer** を開き、検索窓に `source:til-lab` と入れてください。

> [!NOTE]
> **Live Tail ではなく Log Explorer を開いてください。**
> Live Tail は届いたログを流し見する画面で、
> 左側のファセットパネル (Host / Service / Status の絞り込み) がありません。

### 答え合わせ

| 送った内容 | UI でどう変わるか | 確認場所 |
| --- | --- | --- |
| `status: "info"` | **青**の行 | 行の左端の色帯 |
| `status: "warn"` | **オレンジ**の行 | 同上 |
| `status: "error"` | **赤**の行。Error Tracking の対象になる | 同上 |
| (参考) `status` が `OK` と解釈される値 | **緑**の行 | 手順 5 で確認する |
| `hostname: "pretend-vm-01"` | `pretend-vm-01` になる | 一覧の **HOST** 列 |
| `service: "lab1-another-service"` | 他と違う値になる | 一覧の **SERVICE** 列 |
| `ddtags: "env:study,team:platform"` | `env:study` で絞り込めるようになる | 検索窓に `env:study` |

### ここで掴んでおきたいこと

```text
status  → 行の色と Error Tracking
service → Log Explorer の Service ファセット、APM のサービスとの紐付け
host    → Log Explorer の Host ファセット、インフラのホストとの紐付け
ddtags  → 絞り込みの軸
```

Log Explorer の左側にあるファセットパネルを開くと、
`Service` や `Host` の欄に送った値が候補として並んでいるのが確認できます。

予約属性は**ただのラベルではなく、Datadog の機能への入口**です。
`status` を正しく設定しないと「エラーなのに目立たない」になり、
`service` を設定しないと「どのサービスの問題か分からない」になります。

Lab 3 で Azure のログに対して同じことをやります。
`resultType: "Failure"` を `status: "error"` に変換する、という作業です。

---

## 手順 5. 予約属性を「わざと間違える」

成功の形だけ見ていても身につきません。**失敗の形を先に見ます。**

```bash
./scripts/dd-send-log.sh broken
```

4 本の「壊れたログ」が送られます。送信自体は成功 (`202`) します。
壊れるのは Datadog 側の見え方です。

### 4 つの失敗パターン

| # | 何を間違えたか | どう壊れるか | 本番で起きる形 |
| --- | --- | --- | --- |
| 1 | `status: "SEVERE"` | **`OK` 扱い (緑)** になる。深刻なログが「正常」になる | java.util.logging の最高レベルをそのまま送る |
| 2 | `message` を省略 | **JSON 全体が本文**として表示される | 構造化ログだけ出してメッセージを付け忘れ |
| 3 | `ddtags: "env=study;team=platform"` | タグとして認識されず**絞り込めない** | 区切り文字の勘違い (正解は `env:study,team:platform`) |
| 4 | キー名を `msg` にした | **本文として表示されてしまう** | ライブラリの既定キー名が `msg` |

> [!IMPORTANT]
> **1 番がいちばん厄介です。**
>
> `status` の解釈は**値の完全一致ではなく、先頭文字の前方一致** (大文字小文字を区別しない) です。
>
> | 先頭が | → status |
> | --- | --- |
> | `err` | error |
> | `w` | warning |
> | `c` | critical |
> | `f` または `emerg` | emerg |
> | `i` | info |
> | **`o` または `s`、`OK` `Success`** | **OK** |
> | 上記以外 | info |
>
> この規則のせいで、**`SEVERE` は `s` 始まりなので `OK` になります**。
> java.util.logging でいちばん深刻なレベルが、Datadog では「正常」として扱われます。
>
> **ログは届いているので「動いている」ように見えます。**
> 気付くのは「障害が起きたのにアラートが鳴らなかった」ときです。
>
> 逆に `ERR` は `err` 始まりなので**正しく error になります**。
> 「独自の値だから解釈されない」とは限りません。
> **実際にどう表示されるかを必ず自分の目で確認してください。**
>
> 独自のレベル名を使い続ける場合は、パイプラインの status remapper で
> マッピングを定義します (Lab 3 手順 4)。
> 完全な対応表は [第 9 章 9-7](99-reference.md) にあります。

### 確認してみる

```bash
./scripts/dd-search-logs.sh query 'service:lab1-broken'
```

Log Explorer で `service:lab1-broken` を開き、4 本を見比べてください。

| 確認すること | 期待する結果 |
| --- | --- |
| 1 本目 (`SEVERE`) | 行の色が**緑 (OK)** になる。赤ではない |
| 2 本目 (本文なし) | CONTENT 欄に `{"hostname":...}` と JSON がそのまま出る |
| 3 本目 (`ddtags`) | 検索窓に `env:study` と入れてもヒットしない |
| 4 本目 (`msg`) | CONTENT 欄に本文が出てしまう |

> [!NOTE]
> **4 番目は「間違っているのに動いてしまう」例です。**
>
> `msg` は Datadog の Log Message Remapper の既定ソースなので、
> 本文として拾われます。動いてしまうぶん、
> 「`message` が予約属性だ」と知らないまま進んでしまいます。
>
> 別のキー名 (`text` や `body` など) に変えた途端に本文が空になるので、
> 予約属性の名前は正確に覚えておいてください。

---

## 手順 6. Azure 形式の JSON を送ってみる

[第 2 章 2-5](02-log-anatomy.md) で見た Key Vault AuditEvent の実物を、
`ddsource` を**付けずに**送ってみます。

```bash
./scripts/dd-send-log.sh azure
```

### Log Explorer で開いて確認する

`source:til-lab-azure-raw` で検索し、1 件開いてください。

| 確認すること | 結果 |
| --- | --- |
| `status` | **`info` のまま** (`resultType: "Success"` を解釈していない) |
| `service` | **送信時に指定した `lab1-azure-shaped` のまま** (`resourceId` から導出されていない) |
| `operationName` | `message.records[0].operationName` に**埋まったまま** |
| `httpStatusCode` | `message.records[0].properties.httpStatusCode` に**埋まったまま** |
| 本文 | JSON がそのまま表示される |

`status` と `service` に値は入っていますが、**Azure のログの中身を見て決めた値ではありません**。
`status` は既定値、`service` は送信時に手で付けた文字列です。

### なぜこうなるのか

```text
ddsource: "til-lab-azure-raw"
    ↓
Datadog は「知らないソースのログ」と判断する
    ↓
Azure 用の integration pipeline が当たらない
    ↓
何も変換されない
    ↓
records[] のネストがそのまま残り、予約属性は空
```

> [!IMPORTANT]
> **これが「素の Azure ログ」の姿です。**
>
> Lab 2 で本物のログが届くと、もっと整った形で見えます。
> その違いを作っているのは**転送の仕組みではなく、Datadog 側のパイプライン**です。
>
> この区別が付いていないと、ログが思った形で入らないときに
> Azure 側や Container Apps のログを掘って時間を無駄にします。
> 整形は Datadog 側の仕事です。
>
> Lab 3 でこのパイプラインの中身を読み、足りない分を自分で足します。

### 比べてみる価値

この「素の状態」のログは**消さずに残しておいてください**。
Lab 2 で本物が届いたら、2 つを並べて見比べると
パイプラインが何をしているかが一目で分かります。

---

## 手順 7. 上限とエラーを確認する

本番のフォワーダーを自作することになったとき、ここを知らないと詰みます。

### 上限 (公式)

| 項目 | 上限 |
| --- | --- |
| 非圧縮ペイロード全体 | **5 MB** |
| 単一ログ | **1 MB** |
| 配列の要素数 | **1,000 件** |
| 推奨サイズ | 25 KB |

超えると `413` が返ります。

### エラーの切り分け

| ステータス | 原因 | 確認すること |
| --- | --- | --- |
| `202` | 成功 | ― |
| `400` | JSON が壊れている | `jq .` で検証する |
| `403` | API キーが違う / `DD_SITE` が違う | キーとサイトの組み合わせ |
| `404` | **ホスト名が違う** | `api.` ではなく `http-intake.logs.` か |
| `413` | ペイロードが大きすぎる | 5 MB / 1 MB / 1,000 件 |

試してみます。

```bash
# 403 を出す
DD_API_KEY=invalid ./scripts/dd-send-log.sh simple

# 400 を出す (JSON ではない文字列)
./scripts/dd-send-log.sh raw 'not-json'
```

### gzip で送る

本番のフォワーダーは必ず圧縮して送ります。転送量が課金に影響するためです。

```bash
./scripts/dd-send-log.sh gzip
```

`Content-Encoding: gzip` ヘッダが必要です。
これを付けずに圧縮データを送ると `400` になります。

---

## 手順 8. 振り返り

### この Lab で分かったこと

```text
ログの最短経路 = API キー 1 本 + curl
```

Datadog にログを入れること自体は、驚くほど簡単です。
アプリ登録も、OIDC も、ロール割り当ても要りません。

**では Azure のログ収集の何が難しいのか。**

答えは「ログそのもの」ではなく、次の 2 つです。

| 難しさ | 中身 | 扱う Lab |
| --- | --- | --- |
| **ログを Azure から出す経路** | 診断設定、Storage、フォワーダー、対象範囲の制御、課金 | Lab 2 |
| **届いたログを使える形にする** | パイプライン、プロセッサ、標準属性、ファセット | Lab 3 |

そして Lab 4 で「量を制御する」を学びます。

### 予約属性のまとめ

| 予約属性 | 送信時のキー | 設定しないとどうなるか |
| --- | --- | --- |
| `status` | `status` | `info` (青) のまま。エラーが目立たない |
| `service` | `service` | どのサービスか分からない |
| `host` | **`hostname`** | インフラメトリクスと紐付かない |
| `source` | **`ddsource`** | **integration pipeline が当たらない** |
| `message` | `message` | JSON 全体が本文として表示される |

`ddsource` がもっとも重要です。これが整形の起点になります。

### ここで中断する場合

Lab 1 だけで終えても、課金は一切発生していません。Azure リソースも作っていません。
片付けるものもありません。

続ける場合は [Lab 2](04-lab2-forwarding.md) に進みますが、
**その前に [第 1 章 1-7](01-prerequisites.md) のコストの前提と
[第 8 章](08-cleanup.md) に目を通してください。**
Lab 2 からは実際にお金が動きます。

---

## Lab 1 の確認クイズ

1. Intake の成功レスポンスは何ですか？ ボディには何が入っていますか？
1. `ddsource` を付けると何が自動で起きますか？
1. `message` を省略するとどうなりますか？
1. `ddtags` の正しい書式を書いてください。
1. この Lab で Azure の課金が発生しない理由は何ですか？
1. `202` が返ったのに Log Explorer で見つかりません。あり得ることですか？

<details>
<summary>答え</summary>

1. `202 Accepted` で、ボディは空の `{}` です。
   「受け取った」だけで、まだインデックスしていないことを表します。
   ログの ID なども返らないので、送った側からは追跡できません。
1. Datadog がそのソース用の integration pipeline を選んで適用します。
   Azure のログなら `resultType` → `status`、`resourceId` → `service` の変換や、
   `properties` のネスト展開が自動で行われます。
   `ddsource` が間違っていると整形が一切されません。
1. **JSON 全体が本文として表示されます**。送信は成功 (`202`) するので気付きにくいです。
   ただし `msg` というキーなら本文として拾われます (Log Message Remapper の既定ソース)。
1. `env:study,team:platform` です。区切りはカンマ、キーと値はコロンです。
   `=` や `;` を使うとタグとして認識されません。
1. Azure リソースを 1 つも作っておらず、ローカルの curl から
   Datadog に直接送っているだけだからです。
1. あり得ます。`202` は受け取った合図でしかなく、その後
   パイプラインと除外フィルタを通ります。除外フィルタに一致すると
   インデックスされないので検索に出ません (Live Tail には出ます)。
   Lab 4 でこの状態を意図的に作ります。

</details>

---

前 ← [第 2 章 ログの構造を理解する](02-log-anatomy.md) ／
次 → [Lab 2: Azure の本物のログを Datadog に流す](04-lab2-forwarding.md)
