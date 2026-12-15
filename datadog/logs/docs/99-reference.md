# 第 9 章 リファレンス

必要になったときに引く用の資料です。通読は不要です。

---

## 9-1. Azure のログの 3 分類

| 種類 | 何のログか | スコープ | 診断設定の置き場所 |
| --- | --- | --- | --- |
| **リソースログ** | リソースの*中*で起きたこと | リソースごと | 各リソースの「診断設定」 |
| **アクティビティログ** | リソースに*対して*行われた操作 | サブスクリプション | サブスクリプションの「アクティビティログ」→ 診断設定のエクスポート |
| **Entra ID ログ** | サインインと監査 | テナント | Entra ID → 「診断設定」 |

違いを 1 行で:

- アクティビティログ = 「誰が Key Vault を**作った**か」
- リソースログ = 「誰が Key Vault の中のシークレットを**読んだ**か」
- Entra ID ログ = 「誰がいつ**サインイン**したか」

> [!NOTE]
> この教材はリソースログだけを扱います。
> アクティビティログと Entra ID ログも Automated Log Forwarding で
> 転送できますが、スコープと設定場所が違うので別途設定が必要です。

---

## 9-2. この教材で使うログカテゴリ

### Key Vault (`Microsoft.KeyVault/vaults`)

| カテゴリ | 内容 | 1 レコード |
| --- | --- | --- |
| `AuditEvent` | データプレーン API へのアクセス記録 | 1〜2 KB |
| `AzurePolicyEvaluationDetails` | Azure Policy の評価結果 | ― |

### App Service (`Microsoft.Web/sites`)

| カテゴリ | 内容 | Windows | Linux | ティア制限 |
| --- | --- | --- | --- | --- |
| `AppServiceHTTPLogs` | HTTP アクセスログ | ✅ | ✅ | なし |
| `AppServiceConsoleLogs` | 標準出力 / 標準エラー | ✅ | ✅ | なし |
| `AppServiceAppLogs` | アプリが出すログ | ✅ | ✅ | なし |
| `AppServicePlatformLogs` | プラットフォームの動作 | ✅ | ✅ | なし |
| `AppServiceAuditLogs` | FTP / Kudu へのログイン | ✅ | ✅ | なし |
| `AppServiceIPSecAuditLogs` | IP 制限の評価 | ✅ | ✅ | なし |
| `AppServiceFileAuditLogs` | ファイル変更 | ✅ | ❌ | **Premium 以上** |
| `AppServiceAntivirusScanAuditLogs` | ウイルススキャン | ✅ | ❌ | **Premium 以上** |

> [!NOTE]
> この教材が F1 (Free) プランで学習できるのは、
> `AppServiceHTTPLogs` にティア制限がないためです。
>
> なお App Service **Plan** (`Microsoft.Web/serverfarms`) の
> プラットフォーム*メトリクス*は Basic 以上でしか取れません。
> ログとメトリクスで制約が違う点に注意してください。

---

## 9-3. カテゴリグループ

診断設定ではカテゴリを個別に指定する代わりに、グループで指定できます。

| 指定方法 | 対象 | 量の予測 | 新カテゴリへの追従 |
| --- | --- | --- | --- |
| `category_group = "allLogs"` | すべてのカテゴリ | ❌ しにくい | ✅ する |
| `category_group = "audit"` | 監査系のカテゴリのみ | △ | ✅ する |
| `category = "AuditEvent"` | 指定したものだけ | ✅ しやすい | ❌ しない |

> [!IMPORTANT]
> **トレードオフです。**
>
> `allLogs` は「将来カテゴリが増えても自動で拾う」ので収集漏れが起きませんが、
> **ある日 Azure がカテゴリを追加すると、取り込み量が勝手に増えます**。
>
> コンプライアンス用途なら `audit`、
> 量を制御したいなら `category` を明示するのが実務的です。

---

## 9-4. Azure リソースログの共通スキーマ

`Part A` (全サービス共通) のフィールドです。

| フィールド | 必須 | 内容 |
| --- | --- | --- |
| `time` | ✅ | イベントの発生時刻 (UTC) |
| `resourceId` | ✅ | リソース ID。**大文字で入ることがある** |
| `tenantId` | △ | テナント ID (テナントログのみ) |
| `operationName` | ✅ | 操作名。Key Vault なら `SecretList` など |
| `operationVersion` | ― | 操作の API バージョン |
| `category` | ✅ | ログカテゴリ |
| `resultType` | ― | 結果。`Success` / `Failure` など |
| `resultSignature` | ― | 結果の詳細。HTTP ステータスなど |
| `resultDescription` | ― | 結果の説明文 |
| `durationMs` | ― | 所要時間 (ミリ秒) |
| `callerIpAddress` | ― | 呼び出し元 IP |
| `correlationId` | ― | 相関 ID。一連の操作を追うのに使う |
| `identity` | ― | 呼び出し元の ID 情報 |
| `level` | ― | `Informational` / `Warning` / `Error` など |
| `location` | ― | リージョン |
| **`properties`** | ― | **サービス固有の情報 (`Part B`)** |

> [!IMPORTANT]
> `properties` の中身はサービスごとに完全に違います。
> 既製の integration pipeline は `Part A` の変換はしますが、
> `Part B` は取りこぼします。そこを埋めるのが
> [Lab 3 手順 3](05-lab3-pipeline.md) の作業です。

Storage Account や Event Hub に出力すると、
これらが `records[]` 配列でラップされます。

---

## 9-5. Key Vault AuditEvent の operationName

命名規則は **ObjectVerb** です (オブジェクト名 + 動詞)。

| オブジェクト | 主な operationName |
| --- | --- |
| Vault | `VaultGet` `VaultPut` `VaultDelete` `VaultPatch` `VaultList` |
| Secret | `SecretGet` `SecretSet` `SecretDelete` `SecretList` `SecretListVersions` |
| Key | `KeyGet` `KeyCreate` `KeyDelete` `KeyList` `KeySign` `KeyVerify` `KeyEncrypt` `KeyDecrypt` |
| Certificate | `CertificateGet` `CertificateCreate` `CertificateDelete` `CertificateList` |

### 監査価値の目安

| operationName | 量 | 監査価値 | 除外の候補 |
| --- | --- | --- | --- |
| `SecretGet` / `KeyDecrypt` | 中 | **高い** (中身へのアクセス) | ❌ 残す |
| `SecretSet` / `KeyCreate` | 低 | **高い** (変更操作) | ❌ 残す |
| `SecretList` / `KeyList` | 高 | 中 (メタデータのみ) | △ |
| `VaultGet` | **高** | **低い** (監視ツールが定期的に叩く) | ✅ **候補** |

`properties` の主なフィールド:

| フィールド | 内容 |
| --- | --- |
| `id` | 操作対象の URI |
| `clientInfo` | User-Agent 相当 (`AZURECLI/2.60.0` など) |
| `requestUri` | リクエスト URI (API バージョン込み) |
| `httpStatusCode` | HTTP ステータスコード |

---

## 9-6. AppServiceHTTPLogs の列

| 列 | 内容 | 寄せるべき標準属性 |
| --- | --- | --- |
| `CIp` | クライアント IP | `network.client.ip` |
| `CsMethod` | HTTP メソッド | `http.method` |
| `CsUriStem` | パス | `http.url_details.path` |
| `CsUriQuery` | クエリ文字列 | `http.url_details.queryString` |
| `ScStatus` | **HTTP ステータスコード** | `http.status_code` |
| `ScSubStatus` | サブステータス | ― |
| `ScWin32Status` | Win32 ステータス | ― |
| `TimeTaken` | 所要時間 (ミリ秒) | `duration` |
| `CsBytes` | リクエストのバイト数 | `network.bytes_read` |
| `ScBytes` | レスポンスのバイト数 | `network.bytes_written` |
| `UserAgent` | User-Agent | `http.useragent` |
| `Referer` | リファラ | `http.referer` |
| `Cookie` | Cookie | ― |
| `CsUsername` | 認証ユーザー | `usr.id` |
| `CsHost` | ホスト名 | ― |
| `SPort` | サーバーポート | ― |
| `ComputerName` | インスタンス名 | ― |
| **`Result`** | **App Service の処理結果** | ⚠ **status に使わない** |

> [!WARNING]
> **`Result` を status にマッピングしてはいけません。**
>
> `Result` は「App Service がリクエストの処理を完了できたか」で、
> **404 を返すこと自体は正常な処理**なので `Success` になります。
>
> これを status にすると 404 や 500 が全部 `info` 扱いになり、
> エラーが目立たずアラートも鳴りません。
> status は `ScStatus` から決めます ([Lab 3 手順 7](05-lab3-pipeline.md))。

---

## 9-7. Datadog の予約属性

| 予約属性 | **送信時のキー名** | 効果 |
| --- | --- | --- |
| `status` | `status` | ログの色。Error Tracking の対象判定 |
| `service` | `service` | Service 一覧。APM との紐付け |
| `host` | **`hostname`** | Host 一覧。インフラメトリクスとの紐付け |
| `source` | **`ddsource`** | **integration pipeline の選択** |
| `message` | `message` | 本文。全文検索の対象 |
| `trace_id` | `trace_id` | APM のトレースへのジャンプ |
| (タグ) | **`ddtags`** | `key:value` のカンマ区切り |

### status の解釈ルール

**値の完全一致ではなく、先頭文字の前方一致で決まります (大文字小文字を区別しない)。**

| 先頭が | → status |
| --- | --- |
| `emerg` または `f` | emerg (0) |
| `a` | alert (1) |
| `c` | critical (2) |
| `err` | error (3) |
| `w` | warning (4) |
| `n` | notice (5) |
| `i` | info (6) |
| `d` `t` `v` `trace` `verbose` | debug (7) |
| `o` `s`、または `OK` `Success` | **OK** (緑で表示される) |
| **上記以外** | **info (6)** |

0〜7 の整数は Syslog の重大度に対応します。

> [!WARNING]
> **前方一致なので、独自のログレベル名が意図せず変換されます。**
>
> | 値 | 実際の status | 問題 |
> | --- | --- | --- |
> | `ERR` | error | 正しく変換される |
> | `FATAL` | emerg | `f` 始まりなので最高深刻度。意図と近い |
> | **`SEVERE`** | **OK** (緑) | **`s` 始まり。java.util.logging の最高レベルが「正常」になる** |
> | `PANIC` | info | 該当ルールなし。info に落ちる |
>
> 「一覧にない値は info になる」と単純には言えません。
> 独自のレベル名を使っている場合は、必ず実際の表示を確認してください。
>
> Azure の `resultType` が取る値もこの規則に従います。
>
> | 値 | 実際の status |
> | --- | --- |
> | `Success` | **OK** (`Success` は明示的に OK へ) |
> | `Failure` | **emerg** (`f` 始まり。error より上の最高深刻度) |
>
> `Failure` が `error` ではなく `emerg` になる点に注意してください。
> 意図した重大度にしたい場合は status remapper で調整します
> ([Lab 3 手順 4](05-lab3-pipeline.md))。
>
> HTTP ステータスコードは解釈できます (2xx/3xx → info、4xx → warn、5xx → error)。

---

## 9-8. 標準属性の主要プレフィックス

| プレフィックス | 用途 | 代表的な属性 |
| --- | --- | --- |
| `http.*` | HTTP | `method` `status_code` `url` `useragent` `referer` `url_details.path` |
| `network.*` | ネットワーク | `client.ip` `client.port` `bytes_read` `bytes_written` |
| `usr.*` | ユーザー | `id` `name` `email` |
| `error.*` | エラー | `kind` `message` `stack` |
| `logger.*` | ロガー | `name` `thread_name` `method_name` |
| `db.*` | データベース | `instance` `statement` `operation` `user` |
| `dns.*` | DNS | `question.name` `question.type` `question.class` |
| `evt.*` | イベント | `name` `outcome` |
| `syslog.*` | syslog | `hostname` `appname` `severity` `facility` |
| `duration` | 所要時間 | (ナノ秒単位) |

> [!NOTE]
> `duration` はナノ秒が基準です。
> Azure の `durationMs` / `TimeTaken` はミリ秒なので、
> そのまま入れると 1,000,000 倍ずれます。
> 単位を揃えるか、別の属性名にしてください。

---

## 9-9. API エンドポイント一覧

> [!IMPORTANT]
> **ログ関連 API は v1 と v2 が混在しています。**
> インデックスとパイプラインが v1、それ以外が v2 という
> 覚えにくい構成なので、ここで引いてください。

| 用途 | メソッド | パス | ホスト | ver | 必要なキー |
| --- | --- | --- | --- | --- | --- |
| **ログを送る** | POST | `/api/v2/logs` | **`http-intake.logs.${DD_SITE}`** | v2 | **API のみ** |
| ログ検索 (POST) | POST | `/api/v2/logs/events/search` | `api.${DD_SITE}` | v2 | API + アプリ |
| ログ検索 (GET) | GET | `/api/v2/logs/events` | `api.${DD_SITE}` | v2 | API + アプリ |
| ログ集計 | POST | `/api/v2/logs/analytics/aggregate` | `api.${DD_SITE}` | v2 | API + アプリ |
| **パイプライン一覧** | GET/POST | `/api/v1/logs/config/pipelines` | `api.${DD_SITE}` | **v1** | API + アプリ |
| パイプライン個別 | GET/PUT/DELETE | `/api/v1/logs/config/pipelines/{id}` | `api.${DD_SITE}` | **v1** | API + アプリ |
| パイプライン順序 | GET/PUT | `/api/v1/logs/config/pipeline-order` | `api.${DD_SITE}` | **v1** | API + アプリ |
| **インデックス一覧** | GET/POST | `/api/v1/logs/config/indexes` | `api.${DD_SITE}` | **v1** | API + アプリ |
| インデックス個別 | GET/PUT | `/api/v1/logs/config/indexes/{name}` | `api.${DD_SITE}` | **v1** | API + アプリ |
| インデックス順序 | GET/PUT | `/api/v1/logs/config/index-order` | `api.${DD_SITE}` | **v1** | API + アプリ |
| Logs to Metrics | GET/POST | `/api/v2/logs/config/metrics` | `api.${DD_SITE}` | v2 | API + アプリ |
| Logs to Metrics 個別 | GET/PATCH/DELETE | `/api/v2/logs/config/metrics/{id}` | `api.${DD_SITE}` | v2 | API + アプリ |
| アーカイブ | GET/POST | `/api/v2/logs/config/archives` | `api.${DD_SITE}` | v2 | API + アプリ |
| モニター | POST | `/api/v1/monitor` (`type: "log alert"`) | `api.${DD_SITE}` | v1 | API + アプリ |

### このリポジトリのスクリプトとの対応

| スクリプト | 叩く API |
| --- | --- |
| `dd-send-log.sh` | `POST /api/v2/logs` |
| `dd-search-logs.sh` | `POST /api/v2/logs/events/search`, `POST /api/v2/logs/analytics/aggregate` |
| `dd-pipeline-show.sh` | `GET /api/v1/logs/config/pipelines`, `pipeline-order` |
| `dd-logs-index.sh` | `GET/PUT /api/v1/logs/config/indexes/{name}` |
| `dd-logs-metric.sh` | `GET/POST/DELETE /api/v2/logs/config/metrics` |
| `dd-create-log-monitor.sh` | `POST /api/v1/monitor` |

---

## 9-10. タグフィルタの構文 (Automated Log Forwarding)

| 書き方 | 意味 |
| --- | --- |
| `dd_log_forward:true` | このタグを持つものだけ |
| `env:prod,env:staging` | **OR** (どちらかに一致すれば対象) |
| `instance-type:c1.*` | ワイルドカード `*` (0 文字以上) |
| `env:prod?` | ワイルドカード `?` (1 文字) |
| `!plan_tier:basic` | **除外**。除外が優先される |

公式の例:

```text
datadog:monitored,env:production,!plan_tier:basic,instance-type:c1.*
```

> [!IMPORTANT]
> **カンマの意味が検索クエリと逆です。**
>
> ```text
> 転送のタグフィルタ : env:prod,env:staging  → prod または staging (OR)
> ログの検索クエリ   : env:prod env:staging  → prod かつ staging (AND)
> ```
>
> 転送のフィルタを AND のつもりで書くと、対象が想定より広くなります。

---

## 9-11. 制限値まとめ

### Datadog

| 項目 | 上限 |
| --- | --- |
| Intake の非圧縮ペイロード | 5 MB |
| Intake の単一ログ | 1 MB |
| Intake の配列の要素数 | 1,000 件 |
| Intake の推奨サイズ | 25 KB |
| ログモニターの評価ウィンドウ | **2 日** |
| ログモニターの groupBy (1 ファセット) | 1,000 グループ |
| ログモニターの groupBy (4 ファセット) | 625 グループ |
| ログモニターの数 | 1,000 件 / org |

### Azure

| 項目 | 上限 |
| --- | --- |
| **診断設定** | **5 件 / リソース** |
| 診断設定の初動遅延 | 最大 90 分 |
| 診断設定の転送先リージョン | リソースと同一である必要あり |
| Log Analytics の data export rule | 10 件 / workspace |

---

## 9-12. 用語集

| 用語 | 意味 |
| --- | --- |
| **診断設定** | リソースログを外部に出すスイッチ。既定は無効 |
| **カテゴリグループ** | `allLogs` / `audit` などカテゴリの束 |
| **コントロールプレーン** | **ログを運ばない管理層**。対象を探し、診断設定を付け、フォワーダーを配備・スケールする。Container Apps job 4 つ (`resources-task` / `diag-settings-task` / `deployer-task` / `scaling-task`)。Azure RBAC を持つのはここだけ |
| **データプレーン** | **ログを運ぶ層**。`dd-log-forwarder` ジョブ 1 つ。Azure の権限を持たず、接続文字列と API キーで動く |
| **フォワーダー** | Storage を読んで Datadog に送る側 (Container Apps job) |
| **Intake** | Datadog がログを受け取る入口 |
| **Ingest** | 取り込み。GB 単位で課金される |
| **Index** | 検索できる形での保管。イベント件数 x 保持期間で課金 |
| **パイプライン** | 取り込み時にログを加工する箱。**1 回だけ走る** |
| **プロセッサ** | パイプライン内で 1 つの変換を行う部品 |
| **integration pipeline** | Datadog が用意した既製のパイプライン。読み取り専用 |
| **予約属性** | Datadog の UI が特別扱いする属性名 (6 つ) |
| **標準属性** | Datadog が推奨する命名規約 (`http.*` など) |
| **ファセット** | 属性を検索・集計に使えるようにしたもの |
| **Measure** | 数値用のファセット。平均やパーセンタイルが取れる |
| **除外フィルタ** | インデックスに入れないログを決める設定。**Ingest は止まらない** |
| **サンプリング** | 除外フィルタで一部だけ残す設定。`sample_rate` は「除外する割合」 |
| **Live Tail** | Intake 直後のログを流し見する画面。**除外前が見える** |
| **Logs to Metrics** | ログからメトリクスを生成する機能。除外しても動く |
| **Flex Tier** | 安く長く持つ階層。検索できるが**モニター不可** |
| **アーカイブ** | Azure Blob 等への長期保管。検索不可 |
| **Rehydration** | アーカイブからインデックスに読み戻すこと。取り込み課金が再発生 |

---

## 9-13. 公式ドキュメント

### Datadog

| 内容 | URL |
| --- | --- |
| Azure インテグレーション | <https://docs.datadoghq.com/integrations/azure/> |
| **Azure Automated Log Forwarding** | <https://docs.datadoghq.com/logs/guide/azure-automated-log-forwarding/> |
| Azure 手動ログ転送 | <https://docs.datadoghq.com/logs/guide/azure-manual-log-forwarding/> |
| ログの送信 (HTTP) | <https://docs.datadoghq.com/logs/log_collection/> |
| 予約属性とエイリアシング | <https://docs.datadoghq.com/logs/log_configuration/attributes_naming_convention/> |
| パイプラインとプロセッサ | <https://docs.datadoghq.com/logs/log_configuration/pipelines/> |
| インデックスと除外フィルタ | <https://docs.datadoghq.com/logs/log_configuration/indexes/> |
| Logs to Metrics | <https://docs.datadoghq.com/logs/log_configuration/logs_to_metrics/> |
| ログモニター | <https://docs.datadoghq.com/monitors/types/log/> |
| ログアーカイブ | <https://docs.datadoghq.com/logs/log_configuration/archives/> |
| Flex Logs | <https://docs.datadoghq.com/logs/log_configuration/flex_logs/> |
| Logs API | <https://docs.datadoghq.com/api/latest/logs/> |
| 価格 | <https://www.datadoghq.com/pricing/> |

### Microsoft

| 内容 | URL |
| --- | --- |
| Azure Monitor の診断設定 | <https://learn.microsoft.com/azure/azure-monitor/essentials/diagnostic-settings> |
| リソースログの共通スキーマ | <https://learn.microsoft.com/azure/azure-monitor/essentials/resource-logs-schema> |
| 対応カテゴリの一覧 | <https://learn.microsoft.com/azure/azure-monitor/reference/supported-logs/logs-index> |
| Key Vault のログ | <https://learn.microsoft.com/azure/key-vault/general/logging> |
| App Service の監視リファレンス | <https://learn.microsoft.com/azure/app-service/monitor-app-service-reference> |
| アクティビティログ | <https://learn.microsoft.com/azure/azure-monitor/essentials/activity-log> |

### Terraform

| 内容 | URL |
| --- | --- |
| `azurerm_monitor_diagnostic_setting` | <https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/monitor_diagnostic_setting> |
| `azurerm_key_vault` | <https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/key_vault> |
| `azurerm_linux_web_app` | <https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/linux_web_app> |

---

## 9-14. 付録: メトリクス教材との対応

姉妹教材 [Azure PaaS → Datadog メトリクス収集](../../metrics/README.md) との章の対応です。

| # | メトリクス教材 | ログ教材 (この教材) | 違い |
| --- | --- | --- | --- |
| 0 | 全体像を理解する | [全体像を理解する](00-overview.md) | pull か push か |
| 1 | 事前準備 | [事前準備](01-prerequisites.md) | 必要な権限が「自分に」必要になる |
| 2 | **なぜパスワードが要らないのか** | **[ログの構造を理解する](02-log-anatomy.md)** | ログに認証の話は不要。代わりにデータモデル |
| 3 | Lab 1: Key Vault のメトリクスを出す | [Lab 1: HTTP Logs Intake](03-lab1-http-intake.md) | ログは Azure 抜きで始められる |
| 4 | Lab 2: 監視対象の PaaS を増やす | [Lab 2: 本物のログを流す](04-lab2-forwarding.md) | ログは経路の構築が本番 |
| 5 | Lab 3: 収集範囲とコストを制御する | [Lab 3: パイプライン](05-lab3-pipeline.md) | ログは加工が必要 |
| 6 | Lab 4: ダッシュボードとモニター | [Lab 4: 監視とコスト](06-lab4-monitor-cost.md) | ログはコストが主題 |
| 7 | トラブルシューティング | [トラブルシューティング](07-troubleshooting.md) | 切り分けの段数が多い |
| 8 | 後片付け | [後片付け](08-cleanup.md) | 消し忘れが課金を引きずる |
| 9 | リファレンス | この章 | ― |

### 第 2 章が入れ替わっているのが象徴的

メトリクス教材の第 2 章は「なぜパスワードが要らないのか」(OIDC の話) でした。
ログ教材にその章はありません。**Datadog に Azure の権限を渡さないので、
認証の設計そのものが存在しない**からです。

代わりに「ログの構造を理解する」が入っています。
ログはデータモデルが複雑で、そこを理解しないと加工も検索もできないからです。

**この入れ替わりが、メトリクスとログの違いを一言で表しています。**

| | メトリクスの難所 | ログの難所 |
| --- | --- | --- |
| どこが難しいか | **Azure 側の認証設計** | **Datadog 側のデータ加工** + **量の制御** |

---

前 ← [第 8 章 後片付け](08-cleanup.md) ／
目次 → [README](../README.md)
