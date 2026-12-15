import boto3

def handler(event, context):
    s3 = boto3.client("s3")
    names = [b["Name"] for b in s3.list_buckets().get("Buckets", [])]
    body = s3.get_object(Bucket="pf-bucket", Key="hello.txt")["Body"].read().decode()
    return {"buckets": names, "body": body}
