#!/usr/bin/env bash
# Builds the whole serverless pipeline in the AWS Emulator. Safe to re-run: it resets the lab.
# Re-run after every emulator restart (everything lives in memory).
set -euo pipefail
cd "$(dirname "$0")/.."
: "${AWS_ENDPOINT_URL:?run first: source scripts/env.sh}"
export AWS_PAGER=""
ACCT=$(aws sts get-caller-identity --query Account --output text)
REGION="${AWS_REGION:-us-east-1}"
W=$(mktemp -d)
render() { sed "s/__ACCT__/$ACCT/g; s/__REGION__/$REGION/g" "$1"; }

echo "==> S3 buckets, DynamoDB ledger, SQS alerts queue"
for b in settlement-inbox settlement-reports; do aws s3 mb "s3://$b" >/dev/null 2>&1 || true; done
aws dynamodb delete-table --table-name settlement-ledger >/dev/null 2>&1 || true
aws dynamodb wait table-not-exists --table-name settlement-ledger 2>/dev/null || true
aws dynamodb create-table --table-name settlement-ledger \
  --attribute-definitions AttributeName=payment_id,AttributeType=S \
  --key-schema AttributeName=payment_id,KeyType=HASH --billing-mode PAY_PER_REQUEST >/dev/null
aws dynamodb wait table-exists --table-name settlement-ledger
QURL=$(aws sqs create-queue --queue-name settlement-alerts --query QueueUrl --output text)
aws sqs purge-queue --queue-url "$QURL" >/dev/null 2>&1 || true

echo "==> IAM roles (least privilege) for Lambda, Step Functions and EventBridge"
for r in settle-lambda-role settle-sfn-role settle-events-role; do
  aws iam create-role --role-name "$r" --assume-role-policy-document file://config/trust.json >/dev/null 2>&1 || true
done
aws iam put-role-policy --role-name settle-lambda-role --policy-name settle-lambda --policy-document "$(render config/lambda-policy.json)"
aws iam put-role-policy --role-name settle-sfn-role    --policy-name settle-sfn    --policy-document "$(render config/sfn-policy.json)"
aws iam put-role-policy --role-name settle-events-role --policy-name settle-events --policy-document "$(render config/events-policy.json)"

echo "==> Lambda functions (python3.12)"
declare -A TIMEOUT=( [settle-validate]=10 [settle-process]=3 [settle-report]=10 [settle-alert]=10 )
for fn in settle-validate settle-process settle-report settle-alert; do
  src="lambdas/${fn//-/_}.py"
  python3 -c "import zipfile,sys; z=zipfile.ZipFile(sys.argv[1],'w'); z.write(sys.argv[2], sys.argv[2].split('/')[-1]); z.close()" "$W/$fn.zip" "$src"
  aws lambda delete-function --function-name "$fn" >/dev/null 2>&1 || true
  aws lambda create-function --function-name "$fn" --runtime python3.12 \
    --handler "${fn//-/_}.handler" --role "arn:aws:iam::$ACCT:role/settle-lambda-role" \
    --timeout "${TIMEOUT[$fn]}" --zip-file "fileb://$W/$fn.zip" \
    --environment "Variables={OUTPUT_BUCKET=settlement-reports}" >/dev/null
  aws lambda wait function-active-v2 --function-name "$fn"
  printf "   %-16s timeout=%ss\n" "$fn" "${TIMEOUT[$fn]}"
done

echo "==> Step Functions state machine settlement-pipeline"
SM_ARN="arn:aws:states:$REGION:$ACCT:stateMachine:settlement-pipeline"
aws stepfunctions delete-state-machine --state-machine-arn "$SM_ARN" >/dev/null 2>&1 || true
sleep 1
aws stepfunctions create-state-machine --name settlement-pipeline \
  --role-arn "arn:aws:iam::$ACCT:role/settle-sfn-role" \
  --definition "$(render statemachine/settlement.asl.json)" >/dev/null
echo "   $SM_ARN"

echo "==> EventBridge rule settlement-nightly (the 'scheduler' event starts the pipeline)"
aws events put-rule --name settlement-nightly --state ENABLED \
  --event-pattern '{"source":["lab.scheduler"],"detail-type":["NightlySettlement"]}' >/dev/null
aws events put-targets --rule settlement-nightly \
  --targets "Id=pipeline,Arn=$SM_ARN,RoleArn=arn:aws:iam::$ACCT:role/settle-events-role" >/dev/null

rm -rf "$W"
echo
echo "Setup complete. Healthy run:  bash scripts/run.sh   then   bash scripts/status.sh"
