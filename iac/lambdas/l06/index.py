"""Placeholder de prueba para L06 (publicar-outbox).

NO ES CODIGO PRODUCTIVO. Este archivo existe unicamente para empaquetar
un artefacto ZIP independiente por funcion desde Terraform (iac/compute.tf)
hasta desplegar el claim/lease SQL del Outbox y publicacion hacia Q03/Q04.
"""

import os

PLACEHOLDER_TEST_HANDLER = True
FUNCTION_ID = "L06"
FUNCTION_ROLE = "publicar-outbox"


def handler(event, context):
    return {
        "service": "bembafarma",
        "function": os.environ.get("FUNCTION_NAME", FUNCTION_ID),
        "role": FUNCTION_ROLE,
        "environment": os.environ.get("ENVIRONMENT", "dev"),
        "placeholder": PLACEHOLDER_TEST_HANDLER,
        "status": "placeholder_not_implemented",
        "message": "Handler placeholder de prueba para L06; reemplazar por logica real.",
        "received_keys": sorted(event.keys()) if isinstance(event, dict) else [],
    }
