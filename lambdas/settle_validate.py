"""Step 1 - Validate: read the day's payments file from S3 and check every line.
A bad line is a BUSINESS error (ValidationError): retrying will never fix it."""
import json
import boto3

HEADER = "payment_id,account,amount_cents,currency,value_date"
CURRENCIES = {"USD", "MXN", "EUR"}

class ValidationError(Exception):
    pass

def handler(event, context):
    detail = event.get("detail", event)          # started by EventBridge (detail) or by hand
    bucket = detail.get("bucket", "settlement-inbox")
    key = detail["file"]
    body = boto3.client("s3").get_object(Bucket=bucket, Key=key)["Body"].read().decode()
    lines = body.strip().split("\n")
    if lines[0].strip() != HEADER:
        raise ValidationError(f"{key} line 1: unexpected header {lines[0][:60]!r}")
    for n, line in enumerate(lines[1:], start=2):
        f = line.strip().split(",")
        if len(f) != 5:
            raise ValidationError(f"{key} line {n}: expected 5 fields, got {len(f)}: {line[:60]!r}")
        if not f[2].isdigit():
            raise ValidationError(f"{key} line {n}: amount_cents {f[2]!r} is not a whole number")
        if f[3] not in CURRENCIES:
            raise ValidationError(f"{key} line {n}: unknown currency {f[3]!r}")
    rows = len(lines) - 1
    print(json.dumps({"step": "validate", "file": key, "rows": rows, "result": "OK"}))
    return {"bucket": bucket, "file": key, "rows": rows}
