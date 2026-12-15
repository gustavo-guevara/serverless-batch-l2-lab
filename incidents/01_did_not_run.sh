#!/usr/bin/env bash
# INC-01: the nightly run never happened. Two changes from last weekend's maintenance:
# the rule was disabled for the window and never re-enabled, and a "permissions cleanup"
# replaced the EventBridge role policy.
set -u; cd "$(dirname "$0")/.."
: "${AWS_ENDPOINT_URL:?run first: source scripts/env.sh}"
export AWS_PAGER=""
echo "[INC-01] Maintenance window MW-0412 (last weekend)..."
aws events disable-rule --name settlement-nightly
aws iam put-role-policy --role-name settle-events-role --policy-name settle-events --policy-document \
  '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Action":"states:DescribeExecution","Resource":"*"}]}'
echo "[INC-01] 02:00 - the scheduler fires the nightly event..."
bash scripts/run.sh "$(date +%F)" 200 >/dev/null
sleep 5
cat <<'MSG'

TICKET P2 (08:30): "Finance has no settlement report for today. Nobody was paged,
                    so we assumed everything ran fine."

Your job: find out whether the pipeline failed or never ran at all, why, and get
today's settlement done.  Start with: bash scripts/status.sh
MSG
