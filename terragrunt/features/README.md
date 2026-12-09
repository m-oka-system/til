# Terragrunt 機能リファレンス

Terragrunt の全機能を体系的にまとめたドキュメントです。

> 公式ドキュメント: https://terragrunt.gruntwork.io/docs/features/

## 目次

### 基本概念

| # | 機能 | 説明 |
| --- | --- | --- |
| 1 | [Units](./01-units.md) | 最小のデプロイ可能なインフラ単位 |
| 2 | [Stacks](./02-stacks.md) | 複数ユニットをまとめて管理するスタック |
| 3 | [Includes](./03-includes.md) | DRY なアーキテクチャを実現するインクルード機構 |
| 4 | [State Backend](./04-state-backend.md) | リモートステート設定の一元管理 |

### 実行制御

| # | 機能 | 説明 |
| --- | --- | --- |
| 5 | [Run Queue](./05-run-queue.md) | 複数ユニットの実行順序・並行制御 |
| 6 | [Extra Arguments](./06-extra-arguments.md) | CLI フラグの DRY 化 |
| 7 | [Hooks](./07-hooks.md) | コマンド前後のカスタムアクション |
| 8 | [Runtime Control](./08-runtime-control.md) | Feature Flag・エラー制御・除外制御 |
| 9 | [Filters](./09-filters.md) | 柔軟なクエリ言語によるユニット選択 |
| 10 | [Auto Init](./10-auto-init.md) | 自動初期化 |

### 開発支援

| # | 機能 | 説明 |
| --- | --- | --- |
| 11 | [Catalog](./11-catalog.md) | モジュールカタログの検索と管理 |
| 12 | [Scaffold](./12-scaffold.md) | テンプレートからのコード自動生成 |
| 13 | [Authentication](./13-authentication.md) | AWS 認証とマルチアカウント戦略 |
| 14 | [Debugging](./14-debugging.md) | デバッグ・ログ・テレメトリ |

### パフォーマンス・高度な機能

| # | 機能 | 説明 |
| --- | --- | --- |
| 15 | [Provider Cache Server](./15-provider-cache-server.md) | プロバイダのキャッシュサーバ |
| 16 | [Automatic Provider Cache Dir](./16-auto-provider-cache-dir.md) | 自動プロバイダキャッシュディレクトリ |
| 17 | [Content Addressable Store (CAS)](./17-cas.md) | コンテンツアドレッサブルストアによる重複排除 |
| 18 | [IaC Engines](./18-iac-engines.md) | IaC 実行エンジンのカスタマイズ |
| 19 | [Run Report](./19-run-report.md) | 実行レポートの生成と分析 |

## 全体像

```text
┌─────────────────────────────────────────────────────────────────┐
│                        Terragrunt                               │
│                                                                 │
│  ┌──────────┐  ┌──────────┐  ┌──────────┐  ┌──────────────┐   │
│  │  Unit A   │  │  Unit B   │  │  Unit C   │  │   Unit D     │   │
│  │  (VPC)    │  │  (MySQL)  │  │  (App)    │  │   (Redis)    │   │
│  └────┬─────┘  └────┬─────┘  └─────┬────┘  └──────────────┘   │
│       │              │              │                           │
│       └──────────────┴──────┬───────┘                           │
│                             │                                   │
│                    ┌────────▼────────┐                           │
│                    │     Stack       │                           │
│                    │  (DAG 依存関係)  │                           │
│                    └────────┬────────┘                           │
│                             │                                   │
│         ┌───────────────────┼───────────────────┐               │
│         │                   │                   │               │
│  ┌──────▼──────┐  ┌────────▼──────┐  ┌─────────▼─────┐        │
│  │   Include    │  │ State Backend │  │ Extra Args     │        │
│  │  (DRY 設定)  │  │  (S3/GCS)     │  │  (CLI Flags)  │        │
│  └─────────────┘  └───────────────┘  └───────────────┘        │
└─────────────────────────────────────────────────────────────────┘
```
