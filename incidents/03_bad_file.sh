#!/usr/bin/env bash
# INC-03: someone opened the CSV in a spreadsheet and saved it: line 137 has "1,250.00".
set -u; cd "$(dirname "$0")/.."
: "${AWS_ENDPOINT_URL:?run first: source scripts/env.sh}"
echo "[INC-03] Provider uploads today's file (edited by hand after an audit question)..."
bash scripts/run.sh 2026-12-15 200 137 >/dev/null
sleep 8
cat <<'MSG'

TICKET P2: "Settlement FAILED again. Can you just re-run it?"

Your job: before re-running anything, find out whether a re-run can work at all.
Compare this failure with INC-02: how many attempts, and why.
Start with: bash scripts/alerts.sh   then   bash scripts/history.sh
MSG
