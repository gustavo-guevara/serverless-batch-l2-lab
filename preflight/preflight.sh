#!/usr/bin/env bash
# Checks which Lambda / Step Functions / EventBridge features the local AWS Emulator supports,
# so the lab is built only on what really works. Takes ~2 minutes. Prints a PASS/FAIL table.
#   Terminal 1: aws-emulator
#   Terminal 2: source scripts/env.sh && bash preflight/preflight.sh
set -u
cd "$(dirname "$0")"
: "${AWS_ENDPOINT_URL:?run first: source scripts/env.sh}"
export AWS_PAGER=""
W=$(mktemp -d)
RESULTS=()
rec() { RESULTS+=("$(printf '%-4s  %-34s %s' "$1" "$2" "$3")"); printf '%-4s  %-34s %s\n' "$1" "$2" "$3"; }
ACCT=$(aws sts get-caller-identity --query Account --output text 2>/dev/null) || { echo "Emulator not answering"; exit 1; }
REGION="${AWS_REGION:-us-east-1}"
echo "Emulator OK, account $ACCT, region $REGION"; echo

# ---- IAM role (not enforced by the emulator, but the APIs require one)
aws iam create-role --role-name pf-role --assume-role-policy-document \
  '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":["lambda.amazonaws.com","states.amazonaws.com","events.amazonaws.com"]},"Action":"sts:AssumeRole"}]}' \
  >/dev/null 2>&1
ROLE="arn:aws:iam::$ACCT:role/pf-role"
# Round 1 showed the emulator DOES enforce IAM: grant the role what the checks need.
aws iam put-role-policy --role-name pf-role --policy-name pf-permissions --policy-document '{
  "Version":"2012-10-17","Statement":[
    {"Effect":"Allow","Action":["logs:CreateLogGroup","logs:CreateLogStream","logs:PutLogEvents"],"Resource":"*"},
    {"Effect":"Allow","Action":["s3:ListAllMyBuckets","s3:GetObject"],"Resource":"*"},
    {"Effect":"Allow","Action":["lambda:InvokeFunction"],"Resource":"*"},
    {"Effect":"Allow","Action":["states:StartExecution"],"Resource":"*"}]}' >/dev/null 2>&1 \
  && echo "IAM: pf-role has logs, s3, lambda:InvokeFunction and states:StartExecution permissions"

# ---- 1. Lambda: create + invoke
python3 - "$W" <<'PY'
import sys, zipfile
w = sys.argv[1]
for name, src in (("basic.zip", "pf_basic.py"), ("sdk.zip", "pf_sdk.py")):
    with zipfile.ZipFile(f"{w}/{name}", "w") as z:
        z.write(src, src)
PY
if aws lambda create-function --function-name pf-basic --runtime python3.12 --handler pf_basic.handler \
     --role "$ROLE" --timeout 3 --zip-file "fileb://$W/basic.zip" >"$W/create.json" 2>"$W/create.err"; then
  aws lambda wait function-active-v2 --function-name pf-basic 2>/dev/null
  rec PASS "lambda create-function python3.12" ""
else
  rec FAIL "lambda create-function python3.12" "$(head -c 150 "$W/create.err")"
fi
aws lambda invoke --function-name pf-basic --cli-binary-format raw-in-base64-out \
  --payload '{"hello":"world"}' "$W/out1.json" >"$W/inv1.json" 2>"$W/inv1.err"
if grep -q '"ok": *true' "$W/out1.json" 2>/dev/null; then rec PASS "lambda invoke (success)" "$(head -c 60 "$W/out1.json")"
else rec FAIL "lambda invoke (success)" "$(cat "$W/inv1.err" "$W/out1.json" 2>/dev/null | head -c 150)"; fi

# ---- 2. Lambda: handler error
aws lambda invoke --function-name pf-basic --cli-binary-format raw-in-base64-out \
  --payload '{"fail":true}' "$W/out2.json" >"$W/inv2.json" 2>/dev/null
if grep -q FunctionError "$W/inv2.json"; then rec PASS "lambda handler error -> FunctionError" "$(head -c 80 "$W/out2.json")"
else rec FAIL "lambda handler error -> FunctionError" "$(head -c 120 "$W/inv2.json")"; fi

# ---- 3. Lambda: timeout (Timeout=3, sleeps 5)
T0=$(date +%s)
aws lambda invoke --function-name pf-basic --cli-binary-format raw-in-base64-out \
  --payload '{"sleep":5}' "$W/out3.json" >"$W/inv3.json" 2>/dev/null
T1=$(date +%s)
if grep -qi "timed out" "$W/out3.json"; then rec PASS "lambda timeout enforced" "$(( T1 - T0 ))s: $(head -c 70 "$W/out3.json")"
else rec FAIL "lambda timeout enforced" "$(( T1 - T0 ))s: $(cat "$W/inv3.json" "$W/out3.json" | tr -d '\n' | head -c 120)"; fi

# ---- 4. CloudWatch Logs for Lambda
sleep 2
LOGS=$(aws logs filter-log-events --log-group-name /aws/lambda/pf-basic --query 'events[].message' --output text 2>"$W/logs.err")
if grep -q "preflight invoked" <<<"$LOGS"; then
  rec PASS "cloudwatch logs from lambda" "REPORT lines: $(grep -o 'REPORT' <<<"$LOGS" | wc -l)"
else rec FAIL "cloudwatch logs from lambda" "$(head -c 120 "$W/logs.err")"; fi

# ---- 5. Lambda using boto3 against the emulator (S3)
aws s3 mb s3://pf-bucket >/dev/null 2>&1; echo "hi from s3" > "$W/hello.txt"; aws s3 cp "$W/hello.txt" s3://pf-bucket/hello.txt >/dev/null 2>&1
aws lambda create-function --function-name pf-sdk --runtime python3.12 --handler pf_sdk.handler \
  --role "$ROLE" --timeout 10 --zip-file "fileb://$W/sdk.zip" >/dev/null 2>&1
aws lambda wait function-active-v2 --function-name pf-sdk 2>/dev/null
aws lambda invoke --function-name pf-sdk "$W/out5.json" >/dev/null 2>&1
if grep -q "hi from s3" "$W/out5.json" 2>/dev/null; then rec PASS "lambda uses boto3 -> S3" ""
else rec FAIL "lambda uses boto3 -> S3" "$(head -c 150 "$W/out5.json")"; fi

# ---- 6. Lambda reserved concurrency -> throttling
if aws lambda put-function-concurrency --function-name pf-basic --reserved-concurrent-executions 1 >/dev/null 2>"$W/conc.err"; then
  for i in 1 2 3; do
    aws lambda invoke --function-name pf-basic --cli-binary-format raw-in-base64-out \
      --payload '{"sleep":2}' "$W/c$i.json" >"$W/c$i.meta" 2>"$W/c$i.err" &
  done; wait
  if grep -qi "TooManyRequests\|Rate Exceeded\|throttl" "$W"/c*.err 2>/dev/null; then rec PASS "lambda concurrency throttling" "TooManyRequestsException seen"
  else rec FAIL "lambda concurrency throttling" "3 parallel invokes, limit 1: no throttle"; fi
  aws lambda delete-function-concurrency --function-name pf-basic >/dev/null 2>&1
else rec FAIL "lambda concurrency throttling" "$(head -c 120 "$W/conc.err")"; fi

# ---- 7. Step Functions: Task -> Lambda with Retry and Catch
FN_ARN="arn:aws:lambda:$REGION:$ACCT:function:pf-basic"
DEF=$(cat <<JSON
{"StartAt":"CallLambda","States":{
  "CallLambda":{"Type":"Task","Resource":"$FN_ARN",
    "Retry":[{"ErrorEquals":["States.ALL"],"IntervalSeconds":1,"MaxAttempts":2,"BackoffRate":1.0}],
    "Catch":[{"ErrorEquals":["States.ALL"],"Next":"Handled","ResultPath":"\$.error"}],
    "End":true},
  "Handled":{"Type":"Pass","End":true}}}
JSON
)
SM_ARN=$(aws stepfunctions create-state-machine --name pf-sm --role-arn "$ROLE" --definition "$DEF" \
  --query stateMachineArn --output text 2>"$W/sm.err")
if [[ -n "$SM_ARN" && "$SM_ARN" != None ]]; then
  rec PASS "stepfunctions create-state-machine" ""
  EX_OK=$(aws stepfunctions start-execution --state-machine-arn "$SM_ARN" --input '{"n":1}' --query executionArn --output text)
  EX_FAIL=$(aws stepfunctions start-execution --state-machine-arn "$SM_ARN" --input '{"fail":true}' --query executionArn --output text)
  sleep 8
  ST_OK=$(aws stepfunctions describe-execution --execution-arn "$EX_OK" --query status --output text 2>/dev/null)
  [[ "$ST_OK" == SUCCEEDED ]] && rec PASS "stepfunctions task->lambda success" "" || rec FAIL "stepfunctions task->lambda success" "status=$ST_OK"
  ST_F=$(aws stepfunctions describe-execution --execution-arn "$EX_FAIL" --query status --output text 2>/dev/null)
  HIST=$(aws stepfunctions get-execution-history --execution-arn "$EX_FAIL" --query 'events[].type' --output text 2>/dev/null)
  NSCHED=$(grep -o "LambdaFunctionScheduled\|TaskScheduled" <<<"$HIST" | wc -l)
  [[ "$NSCHED" -ge 3 ]] && rec PASS "stepfunctions Retry" "$NSCHED attempts" || rec FAIL "stepfunctions Retry" "$NSCHED attempts (expected 3)"
  [[ "$ST_F" == SUCCEEDED ]] && grep -q PassStateEntered <<<"$HIST" \
    && rec PASS "stepfunctions Catch" "failed task caught" || rec FAIL "stepfunctions Catch" "status=$ST_F"
else rec FAIL "stepfunctions create-state-machine" "$(head -c 150 "$W/sm.err")"; fi

# ---- 8. Step Functions: FAILED execution + redrive
DEF2="{\"StartAt\":\"CallLambda\",\"States\":{\"CallLambda\":{\"Type\":\"Task\",\"Resource\":\"$FN_ARN\",\"End\":true}}}"
SM2=$(aws stepfunctions create-state-machine --name pf-sm-noretry --role-arn "$ROLE" --definition "$DEF2" --query stateMachineArn --output text 2>/dev/null)
if [[ -n "$SM2" ]]; then
  EX2=$(aws stepfunctions start-execution --state-machine-arn "$SM2" --input '{"fail":true}' --query executionArn --output text)
  sleep 4
  ST2=$(aws stepfunctions describe-execution --execution-arn "$EX2" --query '[status,error]' --output text 2>/dev/null)
  [[ "$ST2" == FAILED* ]] && rec PASS "stepfunctions FAILED + error" "$ST2" || rec FAIL "stepfunctions FAILED + error" "$ST2"
  if aws stepfunctions redrive-execution --execution-arn "$EX2" >/dev/null 2>"$W/redrive.err"; then
    rec PASS "stepfunctions redrive-execution" ""
  else rec FAIL "stepfunctions redrive-execution" "$(head -c 120 "$W/redrive.err")"; fi
fi

# ---- 9. EventBridge rule (event pattern) -> Step Functions
if [[ -n "${SM_ARN:-}" ]]; then
  aws events put-rule --name pf-rule --event-pattern '{"source":["lab.preflight"]}' >/dev/null 2>&1
  aws events put-targets --rule pf-rule --targets "Id=sfn,Arn=$SM_ARN,RoleArn=$ROLE" >/dev/null 2>&1
  BEFORE=$(aws stepfunctions list-executions --state-machine-arn "$SM_ARN" --query 'length(executions)' --output text)
  aws events put-events --entries '[{"Source":"lab.preflight","DetailType":"FileArrived","Detail":"{\"n\":2}"}]' >/dev/null 2>&1
  sleep 5
  AFTER=$(aws stepfunctions list-executions --state-machine-arn "$SM_ARN" --query 'length(executions)' --output text)
  (( AFTER > BEFORE )) && rec PASS "eventbridge rule -> stepfunctions" "executions $BEFORE -> $AFTER" \
    || rec FAIL "eventbridge rule -> stepfunctions" "executions $BEFORE -> $AFTER"

  # ---- 10. EventBridge schedule rule rate(1 minute)
  aws events put-rule --name pf-schedule --schedule-expression "rate(1 minute)" >/dev/null 2>"$W/sched.err" \
    && aws events put-targets --rule pf-schedule --targets "Id=sfn,Arn=$SM_ARN,RoleArn=$ROLE" >/dev/null 2>&1
  BEFORE=$(aws stepfunctions list-executions --state-machine-arn "$SM_ARN" --query 'length(executions)' --output text)
  echo "      (waiting 75 s to see if the schedule fires...)"
  sleep 75
  AFTER=$(aws stepfunctions list-executions --state-machine-arn "$SM_ARN" --query 'length(executions)' --output text)
  (( AFTER > BEFORE )) && rec PASS "eventbridge schedule rate(1 minute)" "executions $BEFORE -> $AFTER" \
    || rec FAIL "eventbridge schedule rate(1 minute)" "no execution in 75 s $(head -c 80 "$W/sched.err")"
fi

# ---- cleanup
aws events remove-targets --rule pf-schedule --ids sfn >/dev/null 2>&1; aws events delete-rule --name pf-schedule >/dev/null 2>&1
aws events remove-targets --rule pf-rule --ids sfn >/dev/null 2>&1; aws events delete-rule --name pf-rule >/dev/null 2>&1
for sm in pf-sm pf-sm-noretry; do aws stepfunctions delete-state-machine --state-machine-arn "arn:aws:states:$REGION:$ACCT:stateMachine:$sm" >/dev/null 2>&1; done
aws lambda delete-function --function-name pf-basic >/dev/null 2>&1; aws lambda delete-function --function-name pf-sdk >/dev/null 2>&1
rm -rf "$W"

echo; echo "================ SUMMARY ================"
printf '%s\n' "${RESULTS[@]}"
