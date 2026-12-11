"""Placeholder de prueba para L01 (procesar-webhook-pago).

NO ES CODIGO PRODUCTIVO. Este archivo existe unicamente para empaquetar
un artefacto ZIP independiente por funcion desde Terraform (iac/compute.tf)
hasta desplegar la logica real de validacion x-signature y confirmacion SQL.
"""

import json
import os

PLACEHOLDER_TEST_HANDLER = True
FUNCTION_ID = "L01"
FUNCTION_ROLE = "procesar-webhook-pago"


def handler(event, context):
    return {
        "statusCode": 501,
        "headers": {"Content-Type": "application/json"},
        "body": json.dumps(
            {
                "service": "bembafarma",
                "function": os.environ.get("FUNCTION_NAME", FUNCTION_ID),
                "role": FUNCTION_ROLE,
                "environment": os.environ.get("ENVIRONMENT", "dev"),
                "placeholder": PLACEHOLDER_TEST_HANDLER,
                "status": "placeholder_not_implemented",
                "message": "Handler placeholder de prueba para L01; reemplazar por logica real.",
                "received_keys": sorted(event.keys()) if isinstance(event, dict) else [],
            }
        ),
    }
