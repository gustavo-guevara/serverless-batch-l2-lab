import json, time

def handler(event, context):
    print(json.dumps({"msg": "preflight invoked", "event": event}))
    if event.get("sleep"):
        time.sleep(float(event["sleep"]))
    if event.get("fail"):
        raise ValueError("preflight forced failure")
    return {"ok": True, "echo": event}
