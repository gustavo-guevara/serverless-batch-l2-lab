#!/usr/bin/env bash
# Drop the day's payments file in S3 and fire the nightly event (what the scheduler does at 02:00).
#   bash scripts/run.sh [date] [rows] [bad_line]      defaults: today, 200 rows, no bad line
set -euo pipefail
cd "$(dirname "$0")/.."
: "${AWS_ENDPOINT_URL:?run first: source scripts/env.sh}"
DAY="${1:-$(date +%F)}"; ROWS="${2:-200}"; BAD="${3:-0}"
FILE="payments-$DAY.csv"
python3 scripts/gen_file.py "/tmp/$FILE" "$DAY" "$ROWS" "$BAD"
aws s3 cp "/tmp/$FILE" "s3://settlement-inbox/$FILE" --only-show-errors
echo "Uploaded s3://settlement-inbox/$FILE ($ROWS payments)"
aws events put-events --entries "[{\"Source\":\"lab.scheduler\",\"DetailType\":\"NightlySettlement\",\"Detail\":\"{\\\"file\\\":\\\"$FILE\\\"}\"}]" \
  --query 'FailedEntryCount' --output text | sed 's/^/Event sent (FailedEntryCount=/; s/$/)/'
echo "Check in a few seconds:  bash scripts/status.sh"
