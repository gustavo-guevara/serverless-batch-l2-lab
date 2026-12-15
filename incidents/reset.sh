#!/usr/bin/env bash
# Back to a healthy lab (re-runs the full setup).
cd "$(dirname "$0")/.."
: "${AWS_ENDPOINT_URL:?run first: source scripts/env.sh}"
aws s3 rm s3://settlement-reports --recursive >/dev/null 2>&1
aws s3 rb s3://settlement-reports-v2 --force >/dev/null 2>&1
aws s3 rm s3://settlement-inbox --recursive >/dev/null 2>&1
bash scripts/setup.sh
