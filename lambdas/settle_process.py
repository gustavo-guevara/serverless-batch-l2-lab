"""Step 2 - Process: apply each payment to the ledger (DynamoDB), keyed by payment_id,
so re-running the same file never creates duplicates (idempotent)."""
import json, time
import boto3

ROW_CHECK_SECONDS = 0.002     # per-payment compliance check (~2 ms each)

def handler(event, context):
    v = event["validate"]
    s3 = boto3.client("s3")
    ddb = boto3.client("dynamodb")
    lines = s3.get_object(Bucket=v["bucket"], Key=v["file"])["Body"].read().decode().strip().split("\n")[1:]
    totals, batch, written = {}, [], 0
    for line in lines:
        pid, account, cents, cur, vdate = line.strip().split(",")
        time.sleep(ROW_CHECK_SECONDS)
        totals[cur] = totals.get(cur, 0) + int(cents)
        batch.append({"PutRequest": {"Item": {
            "payment_id": {"S": pid}, "account": {"S": account}, "amount_cents": {"N": cents},
            "currency": {"S": cur}, "value_date": {"S": vdate}, "file": {"S": v["file"]}}}})
        if len(batch) == 25:
            ddb.batch_write_item(RequestItems={"settlement-ledger": batch})
            written += len(batch); batch = []
    if batch:
        ddb.batch_write_item(RequestItems={"settlement-ledger": batch})
        written += len(batch)
    print(json.dumps({"step": "process", "file": v["file"], "written": written, "totals_cents": totals}))
    return {"written": written, "totals_cents": totals}
