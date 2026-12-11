"""Placeholder de prueba para L04 (enviar-notificaciones).

NO ES CODIGO PRODUCTIVO. Este archivo existe unicamente para empaquetar
un artefacto ZIP independiente por funcion desde Terraform (iac/compute.tf)
hasta desplegar el envio SES/SNS con idempotencia en DynamoDB (fuera de VPC).
"""

import os

PLACEHOLDER_TEST_HANDLER = True
FUNCTION_ID = "L04"
FUNCTION_ROLE = "enviar-notificaciones"


def handler(event, context):
    records = event.get("Records", []) if isinstance(event, dict) else []
    return {
        "batchItemFailures": [],
        "service": "bembafarma",
        "function": os.environ.get("FUNCTION_NAME", FUNCTION_ID),
        "role": FUNCTION_ROLE,
        "environment": os.environ.get("ENVIRONMENT", "dev"),
        "placeholder": PLACEHOLDER_TEST_HANDLER,
        "status": "placeholder_not_implemented",
        "message": "Handler placeholder de prueba para L04; reemplazar por logica real.",
        "records_received": len(records),
    }
