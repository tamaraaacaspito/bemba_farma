import json
import os


def handler(event, context):
    return {
        "statusCode": 200,
        "headers": {"Content-Type": "application/json"},
        "body": json.dumps({
            "service": "bembafarma",
            "function": os.environ.get("FUNCTION_NAME", "unknown"),
            "environment": os.environ.get("ENVIRONMENT", "dev"),
            "status": "ok"
        }),
    }
