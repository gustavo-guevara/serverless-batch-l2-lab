#!/usr/bin/env bash
# Step-by-step history of an execution (default: the latest), with errors and causes.
#   bash scripts/history.sh [execution-name]
cd "$(dirname "$0")/.."
: "${AWS_ENDPOINT_URL:?run first: source scripts/env.sh}"
export AWS_PAGER=""
ACCT=$(aws sts get-caller-identity --query Account --output text); REGION="${AWS_REGION:-us-east-1}"
SM_ARN="arn:aws:states:$REGION:$ACCT:stateMachine:settlement-pipeline"
NAME="${1:-$(aws stepfunctions list-executions --state-machine-arn "$SM_ARN" --query 'executions[0].name' --output text)}"
EX="arn:aws:states:$REGION:$ACCT:execution:settlement-pipeline:$NAME"
aws stepfunctions describe-execution --execution-arn "$EX" --query '{name:name,status:status,error:error}' --output text \
  | sed 's/^/Execution: /'
echo
aws stepfunctions get-execution-history --execution-arn "$EX" --output json | python3 -c '
import json, sys
for e in json.load(sys.stdin)["events"]:
    t = e["type"]
    name = next((v.get("name") for k, v in e.items() if k.endswith("EventDetails") and isinstance(v, dict) and v.get("name")), "")
    det = next((v for k, v in e.items() if k.endswith("EventDetails") and isinstance(v, dict)), {})
    err = det.get("error", "")
    cause = det.get("cause", "")
    if cause:
        try:
            c = json.loads(cause); cause = c.get("errorMessage", cause)
        except Exception:
            pass
    line = "%3s  %-34s %s" % (e["id"], t, name)
    if err:
        line += "\n       error: %s\n       cause: %s" % (err, str(cause)[:220])
    print(line)
'
