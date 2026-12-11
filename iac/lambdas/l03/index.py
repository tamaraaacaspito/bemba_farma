"""Placeholder de prueba para L03 (emitir-documento-fiscal).

NO ES CODIGO PRODUCTIVO. Este archivo existe unicamente para empaquetar
un artefacto ZIP independiente por funcion desde Terraform (iac/compute.tf)
hasta desplegar la emision CPE/GRE en Nubefact y almacenamiento en S3.
"""

import os

PLACEHOLDER_TEST_HANDLER = True
FUNCTION_ID = "L03"
FUNCTION_ROLE = "emitir-documento-fiscal"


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
        "message": "Handler placeholder de prueba para L03; reemplazar por logica real.",
        "records_received": len(records),
    }
