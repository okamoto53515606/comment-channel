#!/bin/bash
# ============================================
# comment-channel デプロイスクリプト
#   1) SAM スタックをデプロイ
#   2) CloudFormation 出力から frontend/js/config.js を生成
#   3) フロントエンドを S3 に同期
#   4) CloudFront のキャッシュを無効化
#
# 使い方:
#   scripts/deploy.sh
#   CC_SIGNING_SECRET=<hex> scripts/deploy.sh   # シークレットを固定したい場合
#
# 注意:
#   - config.js は .gitignore 対象（デプロイ時に生成）
#   - aws s3 sync に --delete は使わない（バケット内の生成物を消さないため）
# ============================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
FRONTEND_DIR="$PROJECT_DIR/frontend"

STACK_NAME="comment-channel"
REGION="${AWS_REGION:-ap-northeast-1}"
SIGNING_SECRET="${CC_SIGNING_SECRET:-$(openssl rand -hex 32)}"

echo "============================================"
echo " comment-channel デプロイ"
echo " リージョン: $REGION"
echo " スタック名: $STACK_NAME"
echo "============================================"
echo ""

# ---- Step 1: SAMビルド ----
echo "[1/5] SAM ビルド..."
cd "$PROJECT_DIR"
sam build --region "$REGION"

# ---- Step 2: SAMデプロイ ----
echo "[2/5] SAM デプロイ..."
sam deploy \
    --stack-name "$STACK_NAME" \
    --region "$REGION" \
    --capabilities CAPABILITY_IAM CAPABILITY_NAMED_IAM \
    --resolve-s3 \
    --no-confirm-changeset \
    --no-fail-on-empty-changeset

# ---- Step 3: 出力の取得 ----
echo "[3/5] CloudFormation 出力を取得..."
stack_output() {
    aws cloudformation describe-stacks \
        --stack-name "$STACK_NAME" \
        --region "$REGION" \
        --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" \
        --output text
}

API_ENDPOINT=$(stack_output ApiEndpoint)
LLM_PROXY_URL=$(stack_output LlmProxyUrl)
CLOUDFRONT_URL=$(stack_output CloudFrontUrl)
S3_BUCKET=$(stack_output S3BucketName)

DISTRIBUTION_ID=$(aws cloudformation describe-stack-resource \
    --stack-name "$STACK_NAME" \
    --region "$REGION" \
    --logical-resource-id CloudFrontDistribution \
    --query "StackResourceDetail.PhysicalResourceId" \
    --output text)

echo "  API Endpoint:    $API_ENDPOINT"
echo "  LLM Proxy URL:   $LLM_PROXY_URL"
echo "  CloudFront:      $CLOUDFRONT_URL"
echo "  S3 Bucket:       $S3_BUCKET"
echo "  Distribution ID: $DISTRIBUTION_ID"

# ---- Step 4: フロントエンドのアップロード ----
echo "[4/5] フロントエンドファイルをS3にアップロード..."

# デプロイ先のエンドポイントを埋め込んだ設定ファイルを生成
CONFIG_JS="window.CC_API_BASE = '${API_ENDPOINT%/}';
window.CC_SIGNING_SECRET = '$SIGNING_SECRET';
window.CC_CLOUDFRONT_URL = '${CLOUDFRONT_URL%/}';
window.CC_LLM_PROXY_URL = '$LLM_PROXY_URL';"

echo "$CONFIG_JS" > "$FRONTEND_DIR/js/config.js"

# 通常アセット（config.js を除く）
aws s3 sync "$FRONTEND_DIR" "s3://$S3_BUCKET/" \
    --region "$REGION" \
    --exclude "*.map" \
    --exclude "js/config.js" \
    --cache-control "public, max-age=3600"

# config.js は内容が毎回変わるためキャッシュさせない
aws s3 cp "$FRONTEND_DIR/js/config.js" "s3://$S3_BUCKET/js/config.js" \
    --region "$REGION" \
    --cache-control "no-cache, max-age=0"

# ---- Step 5: CloudFront 無効化 ----
echo "[5/5] CloudFront キャッシュを無効化..."
INVALIDATION_ID=$(aws cloudfront create-invalidation \
    --distribution-id "$DISTRIBUTION_ID" \
    --paths "/*" \
    --query "Invalidation.Id" \
    --output text)
echo "  Invalidation: $INVALIDATION_ID"

echo ""
echo "============================================"
echo " ✅ デプロイ完了!"
echo ""
echo " 📄 サイト: ${CLOUDFRONT_URL%/}/index.html"
echo ""
echo " 🔑 署名シークレット: $SIGNING_SECRET"
echo "    (config.js に埋め込み済み。フロントエンドのJSからは見えます)"
echo "============================================"
