#!/usr/bin/env bash
# Read (and acknowledge) the on-call alerts in SQS settlement-alerts.
cd "$(dirname "$0")/.."
: "${AWS_ENDPOINT_URL:?run first: source scripts/env.sh}"
QURL=$(aws sqs get-queue-url --queue-name settlement-alerts --query QueueUrl --output text)
while true; do
  OUT=$(aws sqs receive-message --queue-url "$QURL" --max-number-of-messages 10 --wait-time-seconds 1 --output json)
  [[ -z "$OUT" || "$OUT" == *'"Messages": []'* || "$OUT" != *Messages* ]] && break
  echo "$OUT" | python3 -c '
import json, sys
for m in json.load(sys.stdin)["Messages"]:
    print(json.dumps(json.loads(m["Body"]), indent=2)); print(m["ReceiptHandle"], file=open("/tmp/.rh", "a"))'
  while read -r rh; do aws sqs delete-message --queue-url "$QURL" --receipt-handle "$rh"; done < /tmp/.rh; rm -f /tmp/.rh
done
echo "(no more alerts)"
