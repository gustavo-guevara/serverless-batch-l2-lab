#!/usr/bin/env bash
# INC-02: month-end file is 10x bigger; settle-process has a 3-second timeout.
set -u; cd "$(dirname "$0")/.."
: "${AWS_ENDPOINT_URL:?run first: source scripts/env.sh}"
echo "[INC-02] Month-end: the provider sends 2,000 payments instead of the usual 200..."
bash scripts/run.sh 2026-11-30 2000 >/dev/null
echo "[INC-02] Waiting for the pipeline (about 30 s)..."
sleep 30
cat <<'MSG'

TICKET P1: "Month-end settlement FAILED. Finance closes the books today."

Your job: find which step failed and why, check what was already written to the
ledger, fix it, and complete the run without duplicating payments.
Start with: bash scripts/status.sh   then   bash scripts/history.sh
MSG
