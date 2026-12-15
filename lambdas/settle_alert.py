"""Catch handler: page the on-call (SQS settlement-alerts) with which step failed and why."""
import json
import boto3

def handler(event, context):
    if "validate" not in event:
        step = "Validate"
    elif "process" not in event:
        step = "Process"
    else:
        step = "Report"
    err = event.get("error", {})
    detail = event.get("detail", event)
    msg = {"pipeline": "settlement", "failed_step": step, "file": detail.get("file"),
           "error": err.get("Error"), "cause": str(err.get("Cause", ""))[:400]}
    sqs = boto3.client("sqs")
    url = sqs.get_queue_url(QueueName="settlement-alerts")["QueueUrl"]
    sqs.send_message(QueueUrl=url, MessageBody=json.dumps(msg))
    print(json.dumps({"step": "alert", **msg}))
    return msg
