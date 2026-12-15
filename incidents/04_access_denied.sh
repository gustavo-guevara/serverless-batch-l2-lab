#!/usr/bin/env bash
# INC-04: the storage team migrated reports to a new bucket and updated the Lambda's
# configuration, but nobody updated the IAM policy.
set -u; cd "$(dirname "$0")/.."
: "${AWS_ENDPOINT_URL:?run first: source scripts/env.sh}"
export AWS_PAGER=""
echo "[INC-04] CHG-3307: reports move to s3://settlement-reports-v2 ..."
aws s3 mb s3://settlement-reports-v2 >/dev/null 2>&1
aws lambda update-function-configuration --function-name settle-report \
  --environment "Variables={OUTPUT_BUCKET=settlement-reports-v2}" >/dev/null
aws lambda wait function-updated-v2 --function-name settle-report 2>/dev/null
echo "[INC-04] Nightly run..."
bash scripts/run.sh 2026-12-16 200 >/dev/null
sleep 15
cat <<'MSG'

TICKET P2: "Settlement FAILED, but Finance says the payments DO appear in the ledger.
            Is the data good or not?"

Your job: find exactly what failed, what succeeded, and why, then fix it the
least-privilege way (not with s3:*).
Start with: bash scripts/status.sh   then   bash scripts/history.sh
MSG
