# 第 2 章 なぜパスワードが要らないのか (Secretless Auth / OIDC)

> ゴール: 「クライアントシークレットなしで Datadog が Azure にログインできる」仕組みを
> 自分の言葉で説明できるようになる。
> ここを理解しておくと、Lab 1 で貼り付ける 3 行の意味が完全にわかります。

---

## 2-1. 従来の方式とその問題

昔ながらの繋ぎ方はこうです。

```text
Datadog ──「client_id は X、パスワードは Y です」──→ Entra ID
                                                    「OK、トークンあげる」
```

この `Y` が **クライアントシークレット**です。実質パスワードです。

この方式には構造的な問題があります。

| 問題 | 何が起きるか |
| --- | --- |
| 有効期限がある | 最長 2 年。切れると**ある日いきなり監視が止まる**。しかも気づきにくい |
| 保管が必要 | Datadog 側にパスワードを預けることになる |
| ローテーションが必要 | 定期的に作り直して入れ替える運用が発生する |
| 漏洩しうる | Terraform の state、CI のログ、Slack の貼り付け…漏れる経路が多い |

「監視システムの認証情報が切れて監視が止まる」は、わりとよくある事故です。

---

## 2-2. Secretless Auth の考え方

発想を変えます。

> パスワードを預け合うのをやめて、
> **「Datadog が発行した身分証明書なら信じる」** という信頼関係を 1 回だけ作る。

これが **OIDC ワークロード ID フェデレーション (Workload Identity Federation)** です。
GitHub Actions から Azure へデプロイするときに使う仕組みと**まったく同じもの**です。

```text
① Datadog が自前の署名鍵で OIDC トークンを作る
   {
     "iss": "<Datadog の発行者 URL>",     ← 誰が発行したか
     "sub": "<あなたの Datadog 組織の ID>", ← 誰のためのトークンか
     "aud": "api://AzureADTokenExchange",  ← 宛先は Entra ID
     "exp": ...                            ← 短命
   }
                   │
                   ▼
② Datadog ──→ Entra ID 「このトークンと引き換えに、
                           アプリ登録 X のアクセストークンをください」
                   │
                   ▼
③ Entra ID が照合する
     - iss は、アプリ登録 X に登録された issuer と一致するか？
     - sub は、登録された subject と一致するか？
     - aud は api://AzureADTokenExchange か？
     - 署名は、その issuer の公開鍵で検証できるか？
                   │
            すべて一致 ✅
                   ▼
④ Entra ID ──→ Datadog に **短命のアクセストークン** を発行
                   │
                   ▼
⑤ Datadog ──→ Azure Monitor API を叩いてメトリクスを取得
```

**どこにもパスワードが登場しません。**
そして ③ の照合条件は Azure 側に一度書くだけで、期限もありません。

---

## 2-3. Azure 側に置く「3 つの照合条件」

Terraform では `datadog-identity.tf` のこの部分です。

```hcl
resource "azuread_application_federated_identity_credential" "datadog" {
  application_id = azuread_application.datadog.id
  display_name   = "datadog-secretless-auth"

  audiences = ["api://AzureADTokenExchange"]   # ← 固定値
  issuer    = var.datadog_oidc_issuer          # ← Datadog UI からコピー
  subject   = var.datadog_oidc_subject         # ← Datadog UI からコピー
}
```

この 3 つが何を意味するのかを押さえてください。

### `issuer` — 「誰が発行したトークンを信じるか」

Datadog の OIDC 発行者の URL です。
Entra ID はこの URL から**公開鍵を取ってきて署名を検証**します。
だから Datadog の秘密鍵がないと、このトークンは偽造できません。

### `subject` — 「その中のどのワークロードか」

**あなたの Datadog 組織**を表す識別子です。
Datadog の UI では **External ID** という名前で表示されることもあります。

これがないと、「Datadog を使っている別の会社」のトークンでも
あなたの Azure に入れてしまいます。
`issuer` が「どの発行者か」、`subject` が「その発行者の中の誰か」を絞ります。

> **重要**: `issuer` と `subject` は **Datadog の組織ごと・サイトごとに違う値**です。
> ブログや他人のサンプルからコピーしてはいけません。
> 必ず自分の Datadog UI に表示された値を使ってください。

### `audiences` — 「このトークンの宛先」

Azure のワークロード ID フェデレーションでは常に `api://AzureADTokenExchange` です。
「このトークンは Entra ID と交換するためのものだ」という宣言で、
他のサービス向けのトークンを転用される事故 (トークンの再利用攻撃) を防ぎます。
**ここは覚えなくてよく、固定値だと思って構いません。**

---

## 2-4. よくある疑問: マネージド ID では駄目なの？

とても良い質問で、答えは **「Azure 側は可能だが、Datadog 側が対応していないので使えない」** です。

### なぜそもそも「使えそう」に見えるのか

マネージド ID は「パスワードを持たない ID」の代表格です。
しかも Azure のユーザー割り当てマネージド ID (User-Assigned Managed Identity) は、
アプリ登録と同じように**フェデレーション資格情報を持てます**。
だから「アプリ登録の代わりにマネージド ID を使えばいいのでは」と考えるのは自然です。

### なぜ実際には使えないのか

理由は 2 つあります。

#### (1) Datadog は Azure の「外」にいる

マネージド ID の本来の使い方は、
Azure のリソース (VM / App Service / Functions / AKS) に ID をアタッチする形です。
**そのリソースの中で動くコード**が、
ローカルのメタデータエンドポイント (IMDS) からトークンを受け取ります。

```text
[VM の中のコード] ──→ 169.254.169.254 (IMDS) ──→ トークン
```

Datadog は SaaS であって、あなたの Azure サブスクリプションの中では動いていません。
IMDS に手が届かないので、**アタッチ型の使い方は原理的に不可能**です。

#### (2) Datadog のインテグレーションはアプリ登録を前提に作られている

ユーザー割り当てマネージド ID のフェデレーション資格情報を使えば、
理屈の上では外部ワークロードからもマネージド ID として認証できます。
しかし Datadog 側は、

- 公式ドキュメントが「アプリ登録 (app registration) を作る」前提で書かれている
- UI の導線が「Add New App Registration」になっている
- API のフィールドも `client_id` + `tenant_name` + アプリ登録の検証フロー

という作りになっており、**マネージド ID は対応構成として提供されていません**。

### 結論

| やりたいこと | 使えるか |
| --- | --- |
| アプリ登録 + クライアントシークレット | ○ (ただしパスワード運用が発生) |
| アプリ登録 + OIDC フェデレーション | **◎ これを使う** |
| マネージド ID (アタッチ型) | ✕ Datadog は Azure 外なので原理的に不可 |
| マネージド ID (UAMI + フェデレーション) | ✕ Azure 側は可能だが Datadog が非対応 |

そして大事なのは、**アプリ登録を使うことが妥協ではない**という点です。
Secretless Auth にした時点で、

- パスワードはどこにも存在しない
- 有効期限切れによる監視停止も起きない
- 権限は `Monitoring Reader` = 読み取り専用のみ
- `issuer` + `subject` で「あなたの Datadog 組織」だけに限定されている

ので、マネージド ID に期待していた「パスワードレス」は完全に達成できています。

---

## 2-5. もう 1 つの選択肢: Azure Native Integration

資格情報を本当に一切扱いたくない場合、**Azure Native Datadog Integration** という道もあります。

Azure Marketplace から「Datadog」リソースを作ると、
Azure 側がマネージドに Datadog と接続してくれ、
アプリ登録やフェデレーション設定は出てきません。

| | Secretless Auth (この教材) | Azure Native Integration |
| --- | --- | --- |
| 資格情報の管理 | 不要 (信頼設定を 1 回置くだけ) | 不要 (完全にマネージド) |
| 作業場所 | Azure + Datadog の両方 | Azure ポータルだけで完結 |
| 契約 | 既存の Datadog 契約でそのまま | **Datadog の課金を Azure Marketplace 経由にする** |
| 仕組みの学習 | 中身が見えるので学べる | ブラックボックス |
| 向いている場面 | 学習、既存 Datadog 契約がある組織 | Azure 請求に寄せたい組織、台数が多い環境 |

この教材が Secretless Auth を選ぶ理由は、
**仕組みが見えるから**と、**既存の Datadog 契約をそのまま使えるから**です。

実務では Azure Native Integration も十分強い選択肢なので、
「学習が終わったら本番ではこちらを検討する」という進め方もおすすめです。

---

## 2-6. セキュリティ上の注意点

| 項目 | 注意 |
| --- | --- |
| `issuer` / `subject` | 秘密情報ではない (トークンの偽造には Datadog の秘密鍵が必要)。ただし積極的に公開する必要もないので tfvars に入れて Git 管理外にしておく |
| `Monitoring Reader` のスコープ | この教材ではサブスクリプション全体。実務では「監視したいリソースグループだけ」に絞ることも可能 |
| `Monitoring Reader` の中身 | `*/read` を含むので**サブスクリプション内の全リソースの構成情報を読める**。書き込みは一切できないが、「読めてしまう」ことは認識しておく |
| フェデレーション資格情報の数 | 1 つのアプリ登録に複数登録できる。Datadog の組織を増やすときは資格情報を追加する |
| 削除したとき | アプリ登録を削除すれば信頼関係も消える。Datadog 側の登録削除も忘れずに ([第 8 章](08-cleanup.md)) |

---

## 2-7. この章の確認クイズ

1. Secretless Auth で、Azure 側に保存される「秘密」は何ですか？
1. `issuer` だけを設定して `subject` を設定しないと、何が危険ですか？
1. `audiences` の `api://AzureADTokenExchange` は何を表していますか？
1. Datadog がマネージド ID をアタッチして使えない、技術的な理由は何ですか？
1. クライアントシークレット方式で「ある日いきなり監視が止まる」のはなぜですか？

<details>
<summary>答え</summary>

1. 何も保存されません。保存されるのは「issuer / subject / audience が一致したら認証を通す」という**照合条件**だけで、これは秘密情報ではありません。
1. Datadog を使っている他の組織のトークンでも認証が通ってしまいます。`subject` が「どの Datadog 組織か」を絞り込んでいます。
1. 「このトークンの宛先は Entra ID である」という宣言です。他サービス向けのトークンを転用される事故を防ぎます。Azure では固定値です。
1. マネージド ID のアタッチ型はリソース内部の IMDS (169.254.169.254) からトークンを取る仕組みで、Azure の外にいる Datadog は IMDS に到達できないためです。
1. クライアントシークレットには有効期限 (最長 2 年) があり、切れた瞬間に認証が通らなくなるからです。Secretless Auth には期限がありません。

</details>

---

前 ← [第 1 章 事前準備](01-prerequisites.md) ／
次 → [**Lab 1: Key Vault のメトリクスを出す**](03-lab1-keyvault.md)
