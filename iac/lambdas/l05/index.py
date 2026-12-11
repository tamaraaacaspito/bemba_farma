"""Placeholder de prueba para L05 (liberar-reservas).

NO ES CODIGO PRODUCTIVO. Este archivo existe unicamente para empaquetar
un artefacto ZIP independiente por funcion desde Terraform (iac/compute.tf)
hasta desplegar la expiracion atomica de reservas en SQL e invalidacion Redis.
"""

import os

PLACEHOLDER_TEST_HANDLER = True
FUNCTION_ID = "L05"
FUNCTION_ROLE = "liberar-reservas"


def handler(event, context):
    return {
        "service": "bembafarma",
        "function": os.environ.get("FUNCTION_NAME", FUNCTION_ID),
        "role": FUNCTION_ROLE,
        "environment": os.environ.get("ENVIRONMENT", "dev"),
        "placeholder": PLACEHOLDER_TEST_HANDLER,
        "status": "placeholder_not_implemented",
        "message": "Handler placeholder de prueba para L05; reemplazar por logica real.",
        "received_keys": sorted(event.keys()) if isinstance(event, dict) else [],
    }
