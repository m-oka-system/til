# Mac mini の Hermes Agent に iPhone から Tailscale 経由で接続する

確認日: 2026-12-24

Mac mini で動かしている Hermes Agent を、iPhone の公式アプリ「Hermes Agent by Nous Research」から使う手順。
インターネットには公開せず、Tailscale の tailnet 内だけで接続する。

## 構成

iPhone から Mac mini の Webapp までの経路は次のとおり。

```mermaid
flowchart LR
  A["iPhone<br/>Hermes アプリ"] -->|"HTTPS :443<br/>(tailnet 内だけ)"| B["Tailscale Serve<br/>&lt;machine&gt;.&lt;tailnet&gt;.ts.net"]
  B -->|"http://127.0.0.1:9120"| C["Hermes gateway<br/>(Webapp)"]
  C -.->|"サインイン"| D["Nous Portal OAuth"]
```

- Webapp は `127.0.0.1:9120` で待ち受ける（外部から直接は届かない）
- HTTPS と tailnet への公開は `tailscale serve` が担う
- サインインは Nous アカウントの OAuth（アプリでは「Browser」）

## 前提

- Mac mini と iPhone に Tailscale を入れ、同じアカウントでサインイン済み
- tailnet で MagicDNS と HTTPS 証明書が有効（`tailscale serve` で HTTPS を使うのに必要）
- iPhone は iOS 26 以上
- Nous アカウント（自前の Mac に接続するだけなら Nous Cloud の契約は不要）

## 手順

### Hermes gateway の常駐化

```sh
hermes update            # モバイル連携用プラグインも入る
hermes gateway install   # ~/Library/LaunchAgents/ai.hermes.gateway.plist を作成
hermes gateway start
hermes gateway status    # "supervised by launchd" と出れば OK
```

LaunchAgent はログイン時に起動する。
Mac mini はログインしたまま、スリープしない設定にしておく。

デスクトップアプリ版の Hermes では `hermes update` が使えない。

```text
✗ This Hermes runs from inside the desktop app bundle.
Manage updates from within the desktop app.
```

この場合は、アップデートをデスクトップアプリから実行する。

### Tailscale Serve での公開

```sh
tailscale serve --bg 9120
tailscale serve status
# https://<machine>.<tailnet>.ts.net (tailnet only)
# |-- / proxy http://127.0.0.1:9120
```

初めて実行すると「Serve is not enabled on your tailnet.」と表示され、有効化用の URL が出る。
その URL をブラウザで開き、tailnet で Serve を有効にする。

公開をやめるときは次のコマンドを実行する。

```sh
tailscale serve --https=443 off
```

### Nous アカウントでのログイン

```sh
hermes auth add nous     # ブラウザが開くので承認する
```

### Webapp の有効化と URL の登録

```sh
hermes webapp register --public-url https://<machine>.<tailnet>.ts.net
hermes gateway restart --detach
hermes webapp --status   # "Serving at http://127.0.0.1:9120"
```

`register` を実行すると、`~/.hermes/config.yaml` に `webapp.enabled: true` と `webapp.public_url` が保存される。
待ち受け先の既定値は `127.0.0.1:9120` なので、`--host` や `--port` は指定しなくてよい。

サインインが必須になっているかは次のコマンドで確かめる。

```sh
curl -s https://<machine>.<tailnet>.ts.net/api/status
# "auth_required": true, "auth_providers": ["nous"]
```

### iPhone アプリからの接続

1. iPhone の Tailscale をオンにする
1. アプリで「Connect to a Self-Hosted Server」→「Gateway address」を選ぶ
1. Address に `https://<machine>.<tailnet>.ts.net` を入力する
   - 入力例には `:9120` が付いているが、Tailscale Serve 経由ならポートは付けない（443 番で受けている）
1. Sign In で「Browser」を選び、Connect をタップする
1. Nous アカウントでサインインし、使うエージェントを選ぶ

## セキュリティ

| やること | 理由 |
| --- | --- |
| Webapp は `127.0.0.1` で待ち受ける | Tailscale の IP や `0.0.0.0` で直接待ち受けると、経路が増える |
| `tailscale funnel` は使わず、`serve` を使う | funnel はインターネット全体に公開してしまう |
| ルーターで 9120 番を開放しない | TLS も認証の前段もないまま外部に出てしまう |
| パスワード認証より Nous OAuth を使う | パスワード方式は共有の資格情報 1 つだけで MFA もなく、公式ドキュメントも勧めていない |
| Nous アカウントを厳重に守る | サインインした人は Mac のユーザーと同じ権限で、ターミナルも操作できる |
| アプリは Nous Research 公開の公式版だけを使う | 偽アプリに資格情報を渡さないため |
| iPhone を紛失したら Tailscale 管理画面で端末を削除する | tailnet から外せば接続できなくなる |

アプリの登録は https://portal.nousresearch.com/local-dashboards から取り消せる。

## つながらないとき

```sh
tailscale serve status    # 公開先が 127.0.0.1:9120 になっているか
hermes gateway status     # gateway が動いているか
hermes webapp --status    # "The Webapp is off" なら「Webapp の有効化と URL の登録」をやり直す
```

- iPhone の Tailscale がオフになっていないか確認する
- アプリの Address にポート番号を付けていないか確認する

## メモ

- 旧来の `hermes dashboard`（ポート 9119）は非推奨。
iPhone からは gateway の Webapp（ポート 9120）に接続する
- アプリの Sign In には Password と Token もあるが、Nous OAuth で登録した場合は Browser を使う
- Claude Code のサンドボックス内からは `tailscale` と `hermes` の状態を読めない（設定ファイルやロックファイルへのアクセスが拒否される）

## 参考

- [Webapp auth / remote access](https://hermesagent.com/docs/user-guide/features/webapp-auth)
- [Hermes Mobile](https://hermesagent.com/docs/user-guide/mobile)
- [Web Dashboard（非推奨）](https://hermesagent.com/docs/user-guide/features/web-dashboard)
