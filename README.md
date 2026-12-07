# 💬 comment-channel

**AI多様性コメントジェネレーター** — ニュース記事や技術記事に対して、複数のAIペルソナが多様な視点でコメントを生成するブラウザ完結型ツール。

> ⚠️ すべてのコメントはAIによって生成されています。実在の人物・団体の意見ではありません。
> 🔒 生成結果はブラウザ内でのみ表示され、サーバーには一切保存・公開されません。

---

## 🎨 掲示板別デザイン

生成されるHTMLは選択した傾向に応じて各掲示板のデザインを再現：

| 傾向 | デザイン特徴 | AI要約 |
|---|---|---|
| 🤖 Reddit風 | upvote矢印（▲▼）、`u/` 表記、Redditライクな配色 | なし |
| 🗿 2ちゃんねる風 | 番号付きレス、MS Pゴシック風フォント、緑基調 | なし |
| 😤 Yahooコメント風 | 「そう思う/そう思わない」ボタン、Yahoo風レイアウト | ✅ あり |

ペルソナは感情的な人と冷静な人の**両方を必ず混在**させ、
互いに反発して喧嘩腰の議論が生まれるよう設計されています。

---

## 🏗 アーキテクチャ

```
[ブラウザ (SPA)]
  ├── 記事URL入力 → API Gateway → Lambda (記事プロキシ) → 記事取得
  ├── APIキー入力（Gemini/GPT: ブラウザ内のみ。Sakana/Qwen: Lambda Function URL 経由で中継、保存なし）
  ├── ペルソナ生成（Gemini / GPT-5.6-luna / Sakana Namazu / Qwen4 35B-A3B @ ブラウザ）
  ├── コメント生成（Gemini / GPT-5.6-luna / Sakana Namazu / Qwen4 35B-A3B @ ブラウザ、逐次処理＋ライブ表示）
  └── 結果表示 → 📋 HTMLコピー / 💾 HTMLダウンロード

[AWS サーバーレス]
  ├── S3 + CloudFront: フロントエンド静的ホスティング
  ├── API Gateway: REST API (fetch-article のみ)
  ├── Lambda: article-proxy（記事URL取得、CORS回避）
  ├── Lambda: llm-proxy（Sakana Namazu / Qwen Cloud の中継。各 API がブラウザ CORS 非対応のため Function URL で公開）
  └── DynamoDB: レート制限
```

---

## 🔍 Web検索による背景情報取得

**2026-07-19 追加 / 2026-08-04 GPT対応**

記事URLから取得した本文だけではLLMが最新情報や背景を理解できない問題に対応。
Step 2（モデル選択）→ Step 3（ペルソナ設定）遷移時に、選択モデルに応じた
Web検索を実行し、以下を自動取得する：

- 📖 **背景**: トピックの背景情報・時系列
- 💬 **論点**: 世論の主な分かれ目
- 📰 **最近の動向**: 直近の関連ニュース
- 📌 **関連事実**: 重要なファクト

取得した背景情報は Step 3 に表示され、ペルソナ生成・コメント生成の
両プロンプトに自動注入される。

### Gemini 選択時: Google Search Grounding

| モデル | 費用 | 備考 |
|---|---|---|
| Gemini 2.5 Flash-Lite | 入力 $0.1 / 出力 $0.4 / 1M tokens | コメント生成本体とは別モデル |
| Google Search Grounding | 月5,000クエリ無料、以降 $14/1,000クエリ | Gemini APIの無料枠に含まれる |

- 1回のAPIコールで検索→回答が完結（シンプル・高速）
- `groundingMetadata` から参照URLを取得

### GPT-5.6-luna 選択時: OpenAI Responses API web_search

| モデル | 費用 | 備考 |
|---|---|---|
| GPT-5.6-luna | 入力 $0.20 / 出力 $1.20 / 1M tokens | コメント生成と同じモデル（2026-07-30より80%OFF） |
| web_search ツール | Responses API に内蔵 | モデルのトークン料金に含まれる（別途検索API費用は不要）。詳細は公式ドキュメントを参照 |

- 内部的に reasoning → 検索 → reasoning → … → 回答 のマルチステップ
- 複数回の検索＋ページ開封で深い調査が可能（その分低速）
- `url_citation` annotations から参照URLを取得
- reasoning トークンが出力の約50%を消費するため、実質コストはGeminiとほぼ同等

### Sakana Namazu 選択時: Responses API web_search（Lambda プロキシ経由）

| モデル | 費用 | 備考 |
|---|---|---|
| Sakana Namazu (sakana-namazu-v1.0) | 入力 $0.95 / 出力 $4.00 / 1M tokens | コメント生成と同じモデル |
| web_search ツール | $7.00 / 1,000回 | 検索クエリとページ本文取得それぞれ 1 回としてカウント |

- Sakana API がブラウザ CORS 非対応のため、Lambda Function URL で中継
- reasoning トークンが出力上限を大量消費するため、内部で `max_output_tokens` を自動増強（+8192）
- マークダウンコードフェンスで JSON を返すため、フロントエンドで除去処理あり

### Qwen4 35B-A3B 選択時: Responses API web_search（Lambda プロキシ経由）

| モデル | 費用 | 備考 |
|---|---|---|
| Qwen4 35B-A3B (qwen4-35b-a3b) | 入力 $0.06 / 出力 $0.36 / 1M tokens | コメント生成と同じモデル |
| web_search ツール | Singapore は $10.00 / 1,000回（他リージョンは $0.573411 / 1,000回） | 検索1回あたり約 $0.01。`web_search` は agent 戦略と同額 |

- `qwen4-35b-a3b` の `web_search` は **Responses API（`/compatible-mode/v1/responses`）のみ**対応。
  Chat Completions の `enable_search` はこのモデル非対応で、検索ソースも返らない
- 参照URLは `output[]` の `web_search_call.action.sources` から取得
- Qwen Cloud がブラウザ CORS 非対応のため、Lambda Function URL で中継（`/chat/completions` と `/responses`）

---

## 🔒 セキュリティ

| 対策 | 内容 |
|---|---|
| **APIキー非送信** | Gemini/GPT: ブラウザのメモリ内のみ、サーバーに一切送信しない。Sakana/Qwen: CORS回避のため Lambda Function URL を経由するが、保存・ログ出力は一切なし |
| **データ非保存** | 生成結果はすべてブラウザ内で完結、サーバー保存なし |
| **レート制限** | 記事取得API: 同一IP 50回/時間。LLMプロキシ（Sakana中継）: 同一IP 500回/時間。DynamoDBでIPベース制限 |
| **エンドポイント制限** | LLMプロキシは `/v1/responses`（Sakana）、`/chat/completions`・`/responses`（Qwen）のみ許可。汎用プロキシ化を防止 |
| **ドメインブロック** | アダルト・犯罪関連ドメインをブロック |
| **CORS制御** | API Gateway および LLMプロキシ Function URL で `comment-channel.okamomedia.tokyo` のみ許可 |
| **CloudFront OAC** | S3への直接アクセス禁止、CloudFront経由のみ |

---

## 📁 プロジェクト構造

```
comment-channel/
├── frontend/                    # SPA (S3 + CloudFront 静的ホスティング)
│   ├── index.html               # メイン入力画面
│   ├── css/style.css            # スタイル
│   ├── js/
│   │   ├── config.js            # ★デプロイ時に自動生成（API URL）
│   │   ├── utils.js             # ユーティリティ + APIプロキシ呼び出し
│   │   ├── llm.js               # LLM API 呼び出し（Gemini / GPT-5.6-luna）+ Web検索
│   │   ├── personas.js          # ペルソナ動的生成
│   │   ├── comments.js          # コメント生成エンジン
│   │   └── app.js               # メインアプリロジック
│   └── personas/
│       └── country-data.js      # 国・地域データ (9地域47カ国)
├── lambda/
│   ├── article-proxy/           # 記事取得プロキシ (Python)
│   └── llm-proxy/               # Sakana Namazu API 中継 (Python)
├── docs/                        # 実装レポート・生成結果サンプル
│   ├── 20260806_sakana-namazu_report.md
│   ├── 20260806_gemini-3.1-flash-lite.html
│   ├── 20260806_gpt-5.6-luna.html
│   └── 20260806_sakana-namazu-v1.0.html
├── template.yaml                # AWS SAM テンプレート
├── scripts/deploy.sh            # デプロイスクリプト
└── README.md
```

---

## 🚀 デプロイ

### 前提条件
- AWS CLI 設定済み (`aws configure`)
- AWS SAM CLI インストール済み
- Python 3.12+

### デプロイ手順

```bash
cd comment-channel
scripts/deploy.sh
```

`scripts/deploy.sh` は次の処理をまとめて実行します。

1. `sam build` / `sam deploy`（パラメータは template の既定値を使用）
2. CloudFormation 出力（API / LLM Proxy / CloudFront / S3）から `frontend/js/config.js` を生成
3. `aws s3 sync` でフロントエンドをアップロード（**`--delete` は使いません**。バケット内の生成物を消さないため）
4. CloudFront のキャッシュを無効化（`/*`）

シークレットを固定したい場合は `CC_SIGNING_SECRET=<hex> scripts/deploy.sh` のように渡します。
未指定なら毎回新しい値が生成され、`config.js` に埋め込まれます（`config.js` は `.gitignore` 対象）。

手動で実行する場合:

```bash
sam build --region ap-northeast-1
sam deploy \
    --stack-name comment-channel \
    --region ap-northeast-1 \
    --capabilities CAPABILITY_IAM CAPABILITY_NAMED_IAM \
    --resolve-s3 --no-fail-on-empty-changeset

aws s3 sync frontend/ s3://comment-channel-pages-<ACCOUNT_ID>/ \
  --region ap-northeast-1 \
  --cache-control "public, max-age=3600" \
  --exclude "*.map" --exclude "js/config.js"
```

---

## 🎮 使い方

1. **記事URLを入力** → 「記事を取得する」ボタン
2. **APIキーを入力**（Gemini / OpenAI / Sakana のAPIキー。Gemini/GPTはブラウザ内のみ、Sakanaは中継サーバー経由だが保存なし）
3. **ペルソナ設定**:
   - 人数 (1〜100人、デフォルト10)
   - 議論の傾向:
     - 🤖 **Reddit風** — 知的ながらカジュアル。upvote争い。皮肉・ミーム交じり
     - 🗿 **2ちゃんねる風** — 匿名の無法地帯。煽り・スラング・たまに鋭い考察
     - 😤 **Yahooコメント風**（デフォルト）— 説教・上から目線・ご意見番。AI要約つき
   - 対象地域（複数選択可、9地域から。デフォルト: 東アジア・東南アジア・中東・欧州・北米）
4. **免責事項確認 → 生成開始**
5. 生成中のコメントを**ライブ表示**で確認
6. 完了後、**📋 HTMLをコピー** または **💾 HTMLをダウンロード**（掲示板別デザイン）

---

## 💰 コスト目安

| 項目 | 概算 |
|---|---|
| Gemini 3.1 Flash-Lite (10人) | 約 $0.01 〜 $0.03 USD |
| GPT-5.6-luna (10人) | 約 $0.01 〜 $0.03 USD（reasoning 込みでGeminiとほぼ同等） |
| Sakana Namazu (10人) | 約 $0.24 USD（reasoning が出力の約95%を消費するため割高。実測: 37,443入力/51,590出力→$0.242） |
| AWS Lambda (記事プロキシ) | ほぼ無料枠内 |
| S3 + CloudFront | 月数ドル程度 |

---

## 📝 モデル

| モデル | 用途 | 状態 |
|---|---|---|
| Gemini 3.1 Flash-Lite | ペルソナ生成・コメント生成（本体） | ✅ 利用可能 |
| Gemini 2.5 Flash-Lite | Google検索グラウンディング（背景情報） | ✅ 利用可能 |
| Qwen4 35B-A3B | ペルソナ生成・コメント生成・Web検索（Responses API `web_search`）。CORS回避のためLambda中継（2026-12-06 対応） | ✅ 利用可能 |
| GPT-5.6 Luna | ペルソナ生成・コメント生成・Web検索（2026-08-04 対応） | ✅ 利用可能 |
| Sakana Namazu | ペルソナ生成・コメント生成・Web検索。CORS回避のためLambda中継（2026-08-06 対応） | ✅ 利用可能 |

---

## ⚠️ 注意事項

- すべてのコメント・返信はAIが生成したものです
- アダルト・犯罪関連のURLはブロックされます
- Gemini/GPT: APIキーはブラウザ内でのみ使用され、サーバーには一切送信されません
- Sakana Namazu / Qwen4 35B-A3B: APIキーはCORS回避のため中継サーバーを経由しますが、保存・ログ出力は一切ありません
- 生成結果はブラウザ内でのみ表示され、サーバーには保存されません
- コメントの正確性・品質は保証されません

---

## 📄 実装レポート・サンプル

- [Sakana Namazu 実装レポート (2026-08-06)](https://okamoto53515606.github.io/comment-channel/20260806_sakana-namazu_report.md)
- [Gemini 生成サンプル](https://okamoto53515606.github.io/comment-channel/20260806_gemini-3.1-flash-lite.html)
- [GPT-5.6 Luna 生成サンプル](https://okamoto53515606.github.io/comment-channel/20260806_gpt-5.6-luna.html)
- [Sakana Namazu 生成サンプル](https://okamoto53515606.github.io/comment-channel/20260806_sakana-namazu-v1.0.html)

---

## 📜 開発記録

本プロジェクトの初期設計・開発はDeepSeek V4 Proとの対話を通じて行われました。
詳細なやりとりは [prompt_history](prompt_history/20260718-deepseek-v4-pro.txt) を参照してください。
