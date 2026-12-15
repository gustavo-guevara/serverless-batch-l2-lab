# RUNBOOK — serverless-batch-l2-lab

Every terminal: `source scripts/env.sh` first (points the AWS CLI at the emulator).

Toolbox:

| Command | Answers |
|---------|---------|
| `bash scripts/status.sh` | Did it run? Rule state, last executions, alerts, ledger count, reports |
| `bash scripts/history.sh [name]` | Which step failed, how many attempts, error and cause |
| `bash scripts/logs.sh <validate\|process\|report\|alert>` | The Lambda's own log lines and `REPORT` (duration, memory) |
| `bash scripts/alerts.sh` | What on-call was paged with |
| Terminal 1 (emulator log) | Things that never reach a log group, like EventBridge target failures |

First question on every batch ticket: **did it fail, or did it never run?** They need different investigations.

---

## INC-01 — It never ran

```bash
bash incidents/01_did_not_run.sh
bash scripts/status.sh
```

Evidence: no execution for today (or nothing new), no alert, no report. A job that never starts **pages
nobody** — the Catch/Alert path only exists inside an execution. That's why production batch monitoring
needs an "expected by 03:00" check, not just failure alerts.

```bash
aws events describe-rule --name settlement-nightly --query State          # DISABLED
aws events list-targets-by-rule --rule settlement-nightly                 # target + RoleArn used to start it
```

Fix layer 1, re-trigger, and look again:

```bash
aws events enable-rule --name settlement-nightly
bash scripts/run.sh && sleep 5 && bash scripts/status.sh                  # still nothing new
```

Now the event matches, but look at **Terminal 1** (the emulator log):
`"an EventBridge target could not be invoked" ... "code":"NO_PERMISSIONS"`.
In real AWS this shows as the rule's `FailedInvocations` CloudWatch metric (and a target DLQ if configured).
The role EventBridge uses to start the state machine lost `states:StartExecution`:

```bash
aws iam get-role-policy --role-name settle-events-role --policy-name settle-events
```

Fix layer 2 (restore the least-privilege policy from the repo) and re-trigger:

```bash
ACCT=$(aws sts get-caller-identity --query Account --output text)
aws iam put-role-policy --role-name settle-events-role --policy-name settle-events \
  --policy-document "$(sed "s/__ACCT__/$ACCT/; s/__REGION__/$AWS_REGION/" config/events-policy.json)"
bash scripts/run.sh && sleep 8 && bash scripts/status.sh                  # SUCCEEDED, report written
```

---

## INC-02 — Month-end timeout

```bash
bash incidents/02_month_end_timeout.sh
bash scripts/status.sh
bash scripts/history.sh
```

Evidence in the history: `Validate` succeeded, then `Process` was scheduled **3 times** (first try + 2 retries),
each ending in a timeout, then `Alert`, then `SettlementFailed`.

```bash
bash scripts/logs.sh process 20                   # REPORT ... Duration: ~3000 ms, Task timed out
aws lambda get-function-configuration --function-name settle-process --query Timeout     # 3
```

Root cause: `settle-process` checks each payment (~2 ms each). 200 rows ≈ 0.4 s, fine for years;
2,000 rows ≈ 4.2 s > the 3 s timeout. Retrying a timeout caused by volume just times out again.

Before re-running, **check what was already written**: `status.sh` shows ledger items from the partial
attempts. A re-run is safe only because the ledger key is `payment_id` — writing the same payment again
overwrites it instead of duplicating it (idempotency). Without that, a re-run would double-pay.

```bash
aws lambda update-function-configuration --function-name settle-process --timeout 15
aws lambda wait function-updated-v2 --function-name settle-process
bash scripts/run.sh 2026-11-30 2000 && sleep 15 && bash scripts/status.sh
```

Why a new execution and not `redrive-execution`? Redrive restarts from the step that failed — here the
execution ended in the `SettlementFailed` Fail state after Catch/Alert, so redrive would just fail again.
Redrive is for executions that failed in a Task *without* a Catch. A full re-run is fine because every
step is idempotent.

Follow-up: size timeouts for the peak (month-end, quarter-end), not the average; alarm on Lambda duration
approaching the timeout.

---

## INC-03 — Bad data: don't just re-run

```bash
bash incidents/03_bad_file.sh
bash scripts/alerts.sh
bash scripts/history.sh
```

Evidence: `failed_step: Validate`, `error: ValidationError`, cause names the **file and line**. Compare with
INC-02: here the Lambda ran **once**. The state machine's first retrier for `Validate` is
`{"ErrorEquals": ["ValidationError"], "MaxAttempts": 0}`: business errors are never retried, because the
same file will fail the same way forever. Retries are for transient errors (timeouts, throttling).

```bash
aws s3 cp s3://settlement-inbox/payments-2026-12-15.csv - | sed -n '135,139p'
```

Line 137 has `1,250.00`: someone opened the CSV in a spreadsheet, which formatted the amount with a
thousands separator — the extra comma breaks the columns. Nothing was written to the ledger (Validate
runs before Process), so there's nothing to clean up.

Fix: quarantine the bad file and ask the provider for a corrected one, then run it:

```bash
aws s3 mv s3://settlement-inbox/payments-2026-12-15.csv s3://settlement-inbox/quarantine/payments-2026-12-15.csv
bash scripts/run.sh 2026-12-15 200 && sleep 8 && bash scripts/status.sh
```

---

## INC-04 — AccessDenied after a bucket migration

```bash
bash incidents/04_access_denied.sh
bash scripts/status.sh
bash scripts/history.sh
```

Evidence: `Validate` and `Process` succeeded (the ledger has the payments), `Report` failed 3 times with
`AccessDenied` on `PutObject`, naming the role: `assumed-role/settle-lambda-role/settle-report`.

```bash
aws lambda get-function-configuration --function-name settle-report --query Environment   # OUTPUT_BUCKET=settlement-reports-v2
aws iam get-role-policy --role-name settle-lambda-role --policy-name settle-lambda         # WriteReports: settlement-reports/* only
```

The config moved to the new bucket; the policy still only allows the old one. Note that the 2 retries were
wasted: a permissions error is not transient either.

Answer for Finance: **the data is good** (ledger complete); only the summary report is missing.

Least-privilege fix: add the new bucket ARN to the existing statement, not `s3:*` on `*`:

```bash
ACCT=$(aws sts get-caller-identity --query Account --output text)
sed "s/__ACCT__/$ACCT/g; s/__REGION__/$AWS_REGION/g; s|\"arn:aws:s3:::settlement-reports/\*\"|[\"arn:aws:s3:::settlement-reports/*\", \"arn:aws:s3:::settlement-reports-v2/*\"]|" \
  config/lambda-policy.json > /tmp/lambda-policy.json
grep -A2 WriteReports /tmp/lambda-policy.json
aws iam put-role-policy --role-name settle-lambda-role --policy-name settle-lambda --policy-document file:///tmp/lambda-policy.json
bash scripts/run.sh 2026-12-16 200 && sleep 8 && bash scripts/status.sh    # SUCCEEDED, report in -v2
```

Re-running reprocesses the ledger too; that's safe (idempotent). Follow-up: infrastructure changes that move
resources must change config **and** IAM in the same change ticket.

---

## Reset

```bash
bash incidents/reset.sh
```
