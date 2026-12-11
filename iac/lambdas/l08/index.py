"""Placeholder de prueba para L08 (conciliar-fiscal).

NO ES CODIGO PRODUCTIVO. Este archivo existe unicamente para empaquetar
un artefacto ZIP independiente por funcion desde Terraform (iac/compute.tf)
hasta desplegar la conciliacion fiscal con Nubefact y recuperacion en S3.
"""

import os

PLACEHOLDER_TEST_HANDLER = True
FUNCTION_ID = "L08"
FUNCTION_ROLE = "conciliar-fiscal"


def handler(event, context):
    return {
        "service": "bembafarma",
        "function": os.environ.get("FUNCTION_NAME", FUNCTION_ID),
        "role": FUNCTION_ROLE,
        "environment": os.environ.get("ENVIRONMENT", "dev"),
        "placeholder": PLACEHOLDER_TEST_HANDLER,
        "status": "placeholder_not_implemented",
        "message": "Handler placeholder de prueba para L08; reemplazar por logica real.",
        "received_keys": sorted(event.keys()) if isinstance(event, dict) else [],
    }
