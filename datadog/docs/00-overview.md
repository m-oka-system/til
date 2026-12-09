# 第 0 章 全体像を理解する

> ゴール: 「Datadog が Azure のメトリクスをどうやって取っているのか」を
> 自分の言葉で説明できるようになる。

---

## 0-1. まず結論

**Datadog は Azure にエージェントを入れません。**
Azure が標準で持っている **Azure Monitor** というメトリクスの保管庫を、
Datadog が外から API で読みに来ます。

サーバー (VM) の監視では Datadog Agent をインストールしますが、
PaaS (Key Vault、Storage、App Service など) は**中に入れる場所がありません**。
だからクラウド事業者が公開している API を読む、という方式になります。

これを **エージェントレス収集** や **クラウドインテグレーション** と呼びます。

---

## 0-2. 登場人物は 4 つだけ

```text
 ┌─────────────────────────────────────────────────────────────┐
 │ Azure サブスクリプション                                      │
 │                                                             │
 │   ① Azure リソース          ② Azure Monitor                  │
 │   ┌──────────────┐         ┌────────────────────┐          │
 │   │ Key Vault     │ 自動で   │ プラットフォーム     │          │
 │   │ Storage       ├────────→│ メトリクス          │          │
 │   │ App Service   │ 送られる │ (無料・設定不要)     │          │
 │   └──────────────┘         └─────────┬──────────┘          │
 │                                       │                     │
 │   ③ Entra ID アプリ登録                │ 読む                 │
 │   ┌───────────────────────┐           │                     │
 │   │ client_id / tenant_id  │           │                     │
 │   │ + Monitoring Reader    │───────────┘                     │
 │   │   (読み取り専用ロール)   │                                 │
 │   └───────────┬───────────┘                                 │
 └───────────────┼─────────────────────────────────────────────┘
                 │ この身分でログインしてくる
                 │
 ┌───────────────▼─────────────────────────────────────────────┐
 │ ④ Datadog (SaaS)                                            │
 │                                                             │
 │   約 2 分ごとにポーリング → メトリクスに変換 → グラフ / アラート │
 └─────────────────────────────────────────────────────────────┘
```

| # | 登場人物 | 役割 | この教材での作り方 |
| --- | --- | --- | --- |
| ① | Azure リソース | メトリクスの発生源 | Terraform |
| ② | Azure Monitor | メトリクスの保管庫。**自動で有効・追加料金なし** | 何もしない |
| ③ | Entra ID アプリ登録 | Datadog が名乗る「身分証」 | Terraform |
| ④ | Datadog | API を叩いて取り込む側 | GUI または CLI |

**②に対して何もしなくていい**のが大事なポイントです。
Azure の「プラットフォームメトリクス」は、リソースを作った瞬間から自動で収集され、
約 93 日間保持されます。設定は不要で、追加料金もかかりません。

> ログ (診断ログ) は話が別で、Event Hub や Storage への出力設定が必要になり、
> Azure 側に転送料金が発生します。この教材では**メトリクスだけ**を扱います。

---

## 0-3. Datadog 側で何が起きるか

Datadog は読み取ったメトリクスを、次のルールで自分のメトリクスに変換します。

### 名前の変換

Azure Monitor の名前がスネークケースになり、`azure.` プレフィックスと
**リソースプロバイダー名由来の名前空間**が付きます。

| Azure Monitor の名前 | リソースの種類 | Datadog のメトリクス名 |
| --- | --- | --- |
| `ServiceApiHit` | `Microsoft.KeyVault/vaults` | `azure.keyvault_vaults.service_api_hit` |
| `Availability` | `Microsoft.KeyVault/vaults` | `azure.keyvault_vaults.availability` |
| `CpuPercentage` | `Microsoft.Web/serverfarms` | `azure.web_serverfarms.cpu_percentage` |
| `Requests` | `Microsoft.Web/sites` | `azure.app_services.requests` |
| `Transactions` | `Microsoft.Storage/storageAccounts` | `azure.storage_storageaccounts.transactions` |

規則がわかると、知らないサービスでもメトリクス名を推測できるようになります。

### タグの付与

Datadog は各メトリクスに、次のようなタグを自動で付けます。

```text
subscription_id:xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
subscription_name:My Subscription
resource_group:rg-ddstudy-datadog
region:japaneast
name:kv-ddstudy-a1b2c3
resource_id:/subscriptions/.../providers/Microsoft.KeyVault/vaults/kv-ddstudy-a1b2c3
```

さらに、**Azure 側で付けたタグもそのまま Datadog のタグになります**。
だから Terraform で

```hcl
tags = {
  env        = "study"
  managed_by = "terraform"
}
```

と書いておくと、Datadog で `env:study` という絞り込みがそのまま使えます。
これは地味ですが非常に強力で、
「Azure のタグ設計 = Datadog の検索性」と覚えてください。

### ステータス用の特別なメトリクス

`azure.*.count` という形のメトリクスは Azure Monitor にはなく、
**Datadog がリソース一覧 API から独自に作っている**メトリクスです。

```text
azure.keyvault_vaults.count
```

「Key Vault が何個あるか」「それぞれ正常か」を表します。
リソースが消えたことを検知するアラートなどに使えます。

---

## 0-4. 収集の間隔と遅れ

| 項目 | 目安 |
| --- | --- |
| Datadog のポーリング間隔 | 約 2 分 |
| 設定してから最初のメトリクスが出るまで | 最大 10 分 |
| Azure Monitor 自体の集計遅延 | メトリクスにより 1〜5 分程度 |
| 一部のメトリクス (容量系など) | 1 時間粒度のものがある |

**「設定した直後にグラフが出ない」のは正常です。**
これを知らずに設定ミスを疑って壊してしまう人が多いので、まず 10 分待ってください。

---

## 0-5. この教材で使う Azure リソースと、その選定理由

| リソース | Azure の課金 | Datadog の課金 | 選んだ理由 |
| --- | --- | --- | --- |
| Key Vault (Standard) | API 操作数ベース。学習での数百コールは実質 0 円 | ホスト扱いされない = 0 | 操作するとすぐメトリクスが動く。因果関係が見やすい |
| Storage Account (空) | 容量・トランザクション課金。空なら月数円未満 | ホスト扱いされない = 0 | サブ名前空間 (blob/queue/table/file) の構造を学べる |
| App Service Plan **F1 (Free)** | **無料** | **Free/Shared/Dynamic ティアはホストとしてカウントされない** | HTTP メトリクスが学べて、両方とも無料 |
| Linux Web App (F1 上) | プランに含まれる = 追加なし | 同上 | `azure.app_services.*` を動かす |

逆に、この教材では次を**使いません**。

- **Virtual Machine**: Azure 側も課金され、Datadog でも課金ホストになる
- **Log Analytics Workspace**: データ取り込みが従量課金
- **App Service の B1 以上**: Azure 側が時間課金になり、Datadog の課金ホストにもなる
- **診断ログ (Event Hub 転送)**: Azure 側に転送・保管料金が発生する

---

## 0-6. 認証の 3 つの選択肢

Datadog を Azure に繋ぐ方法は 3 通りあります。

| 方法 | 資格情報 | 長所 | 短所 |
| --- | --- | --- | --- |
| ① アプリ登録 + クライアントシークレット | **パスワードあり** | 情報が多く、どこでも動く | シークレットの保管・ローテーションが必要。期限切れで監視が止まる事故が定番 |
| ② アプリ登録 + **Secretless Auth (OIDC)** | **なし** | ローテーション不要。漏洩するパスワードが存在しない | 設定が 1 ステップ増える。ソブリンクラウド非対応 |
| ③ Azure Native Integration (Marketplace) | なし | Azure ポータルで完結。資格情報の概念すら出てこない | Datadog の契約を Azure Marketplace 経由にする必要があり、学習用には重い |

**この教材は ② を採用します。**
「パスワード運用を避けたい」という要件を満たしつつ、
裏で何が起きているかを学べるのが ② だからです。

③ は実務では有力な選択肢なので、[第 2 章](02-secretless-auth.md) で改めて触れます。

---

## 0-7. この章の確認クイズ

1. Datadog は Azure の PaaS にエージェントを入れますか？
1. Azure Monitor のプラットフォームメトリクスを有効にするには、どんな設定が必要ですか？
1. `azure.keyvault_vaults.service_api_hit` の `keyvault_vaults` はどこから来た名前ですか？
1. 設定直後にグラフが出ません。まず何をすべきですか？
1. Terraform でリソースに `env = "study"` というタグを付けると、Datadog 側で何ができますか？

<details>
<summary>答え</summary>

1. 入れません。Azure Monitor の API を外から読みます (エージェントレス)。
1. 何も要りません。リソースを作った時点で自動的に収集されており、追加料金もありません。
1. Azure のリソースの種類 `Microsoft.KeyVault/vaults` から来ています。
1. 10 分待ちます。ポーリング間隔が約 2 分、初回反映に最大 10 分かかります。
1. `env:study` というタグでメトリクスを絞り込めます。Azure のタグは自動で Datadog のタグになります。

</details>

---

次 → [第 1 章 事前準備](01-prerequisites.md)
