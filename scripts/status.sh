#!/usr/bin/env bash
# Pipeline overview: recent executions, the latest one step by step, alerts, ledger and reports.
cd "$(dirname "$0")/.."
: "${AWS_ENDPOINT_URL:?run first: source scripts/env.sh}"
export AWS_PAGER=""
ACCT=$(aws sts get-caller-identity --query Account --output text); REGION="${AWS_REGION:-us-east-1}"
SM_ARN="arn:aws:states:$REGION:$ACCT:stateMachine:settlement-pipeline"
echo "== Rule settlement-nightly: $(aws events describe-rule --name settlement-nightly --query State --output text 2>/dev/null)"
echo "== Last executions"
aws stepfunctions list-executions --state-machine-arn "$SM_ARN" --max-items 5 \
  --query 'executions[].[name,status,startDate]' --output text 2>/dev/null | sed 's/^/  /'
[[ -z "$(aws stepfunctions list-executions --state-machine-arn "$SM_ARN" --query 'executions[0].name' --output text 2>/dev/null | grep -v None)" ]] && echo "  (no executions)"
echo "== Alerts waiting in settlement-alerts: $(aws sqs get-queue-attributes --queue-url "$(aws sqs get-queue-url --queue-name settlement-alerts --query QueueUrl --output text)" --attribute-names ApproximateNumberOfMessages --query Attributes.ApproximateNumberOfMessages --output text)"
echo "== Ledger items (DynamoDB settlement-ledger): $(aws dynamodb scan --table-name settlement-ledger --select COUNT --query Count --output text)"
echo "== Reports"
for b in $(aws s3 ls | awk '{print $3}' | grep '^settlement-reports'); do
  aws s3 ls "s3://$b/" | sed "s|^|  $b: |"
done
