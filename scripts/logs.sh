#!/usr/bin/env bash
# CloudWatch Logs of one Lambda:  bash scripts/logs.sh <validate|process|report|alert> [lines]
cd "$(dirname "$0")/.."
: "${AWS_ENDPOINT_URL:?run first: source scripts/env.sh}"
FN="settle-${1:?usage: logs.sh <validate|process|report|alert> [lines]}"
aws logs filter-log-events --log-group-name "/aws/lambda/$FN" --query 'events[].message' --output text 2>&1 \
  | tr '\t' '\n' | sed '/^\s*$/d' | tail -n "${2:-15}"
