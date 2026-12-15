# serverless-batch-l2-lab

**Level: Advanced** · L2 Production Support lab · AWS Lambda + Step Functions + EventBridge on the local AWS Emulator

A nightly **payments settlement** pipeline, built serverless — the cloud version of a scheduled batch
job chain (the kind you'd otherwise run in Workload Automation / Control-M / Autosys):

```
 scheduler event ──► EventBridge rule ──► Step Functions: settlement-pipeline
 (lab.scheduler)     settlement-nightly     │
                                            ├─ Validate  (Lambda) reads s3://settlement-inbox/payments-<date>.csv
                                            ├─ Process   (Lambda) writes each payment to DynamoDB settlement-ledger
                                            ├─ Report    (Lambda) writes the summary to s3://settlement-reports
                                            └─ on any failure: Alert (Lambda → SQS settlement-alerts) → FAILED
```

Retries are deliberate: transient errors are retried twice with backoff; `ValidationError` (bad data) is
never retried. Every role is least-privilege IAM — and the emulator enforces it.

| # | Incident | What the L2 engineer proves | Fix |
|---|----------|-----------------------------|-----|
| 01 | The nightly run never happened | No execution exists: the rule was disabled, then the EventBridge role could not start the state machine (`NO_PERMISSIONS`) | Re-enable the rule, restore `states:StartExecution`, re-trigger |
| 02 | Month-end file 10× bigger | `Process` timed out 3 times (`Sandbox.Timedout`, 3 s limit); the ledger is half-written | Raise the timeout, re-run; payment_id keys make it idempotent |
| 03 | Hand-edited CSV | `ValidationError` at an exact line, failed on the first attempt — retrying can't help | Quarantine, get a corrected file, re-run |
| 04 | Reports bucket migrated | `AccessDenied` on `s3:PutObject` for the new bucket; ledger complete, report missing | Add only the new bucket ARN to the policy, re-run |

## Layout

```
lambdas/        settle_validate, settle_process, settle_report, settle_alert (Python 3.12)
statemachine/   settlement.asl.json (Retry/Catch per step)
config/         IAM policies (least privilege) and trust policy
scripts/        env, setup, run, status, history, logs, alerts, gen_file.py
incidents/      01..04 + reset
preflight/      checks what the emulator supports (Lambda, Step Functions, EventBridge, IAM)
RUNBOOK.md      step-by-step diagnosis and fixes
```

## Run it

Inside the Ubuntu VM with the AWS Emulator and AWS CLI v2:

```bash
# Terminal 1
aws-emulator
# Terminal 2
source scripts/env.sh
bash preflight/preflight.sh      # optional: what the emulator supports
bash scripts/setup.sh
bash scripts/run.sh && sleep 5 && bash scripts/status.sh
bash incidents/01_did_not_run.sh
# ...follow RUNBOOK.md, then:
bash incidents/reset.sh
```

Everything lives in the emulator's memory: re-run `scripts/setup.sh` after restarting it. All data is synthetic.
