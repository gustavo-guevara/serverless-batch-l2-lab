"""Step 3 - Report: write the settlement summary to the reports bucket (OUTPUT_BUCKET)."""
import json, os
import boto3

def handler(event, context):
    bucket = os.environ.get("OUTPUT_BUCKET", "settlement-reports")
    v, p = event["validate"], event["process"]
    key = "summary-" + v["file"].replace(".csv", ".json")
    report = {"file": v["file"], "rows": v["rows"], "written": p["written"], "totals_cents": p["totals_cents"]}
    boto3.client("s3").put_object(Bucket=bucket, Key=key, Body=json.dumps(report, indent=2).encode())
    print(json.dumps({"step": "report", "bucket": bucket, "key": key}))
    return {"report": f"s3://{bucket}/{key}"}
