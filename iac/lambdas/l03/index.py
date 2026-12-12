"""
L03 - emitir-documento-fiscal
Disparador: SQS q-comprobantes (batch_size=1, ReportBatchItemFailures).
Responsabilidad:
  1. Verificar unicidad fiscal en SQL antes de emitir (nunca duplicar CPE/GRE).
  2. Emitir documento en Nubefact via HTTPS usando secreto de Secrets Manager.
  3. Guardar PDF/XML/CDR en S3 (comprobantes/ o guias/) con SSE-KMS y actualizar SQL.
  4. Reportar batchItemFailures solo ante errores transitorios para reintento SQS.
"""

from __future__ import annotations

import json
import logging
import os
import ssl
import urllib.error
import urllib.request
from typing import Any, Callable, Dict, List, Optional

FUNCTION_ID = "L03"
FUNCTION_ROLE = "emitir-documento-fiscal"
NUBEFACT_API_URL = os.getenv("NUBEFACT_API_URL", "https://api.nubefact.com/api/v1/emit")

logger = logging.getLogger(FUNCTION_ID)
logger.setLevel(os.getenv("LOG_LEVEL", "INFO"))

_SECRET_CACHE: Dict[str, Dict[str, Any]] = {}


def load_secret(secret_arn: str, secrets_client: Any = None) -> Dict[str, Any]:
    if secret_arn in _SECRET_CACHE:
        return _SECRET_CACHE[secret_arn]
    if secrets_client is None:
        import boto3

        client = boto3.client("secretsmanager")
    else:
        client = secrets_client
    raw = client.get_secret_value(SecretId=secret_arn).get("SecretString") or "{}"
    parsed = json.loads(raw)
    _SECRET_CACHE[secret_arn] = parsed
    return parsed


def open_db_connection():
    host = os.environ["DB_PROXY_HOST"]
    port = int(os.getenv("DB_PORT", "5432"))
    user = os.environ["DB_USER"]
    database = os.getenv("DB_NAME", "bembafarma")
    region = os.getenv("AWS_REGION", "us-east-1")

    import boto3

    rds = boto3.client("rds", region_name=region)
    token = rds.generate_db_auth_token(
        DBHostname=host, Port=port, DBUsername=user, Region=region
    )
    ssl_ctx = ssl.create_default_context()

    try:
        import pg8000.dbapi as pg_driver  # type: ignore

        return pg_driver.connect(
            host=host,
            port=port,
            user=user,
            password=token,
            database=database,
            ssl_context=ssl_ctx,
            timeout=5,
        )
    except ImportError:
        import psycopg  # type: ignore

        return psycopg.connect(
            host=host,
            port=port,
            user=user,
            password=token,
            dbname=database,
            sslmode="require",
            connect_timeout=5,
        )


def call_nubefact_emit(payload: Dict[str, Any], token: str, api_url: str = NUBEFACT_API_URL) -> Dict[str, Any]:
    req = urllib.request.Request(
        api_url,
        data=json.dumps(payload).encode("utf-8"),
        headers={
            "Authorization": f"Token token={token}",
            "Content-Type": "application/json",
            "Accept": "application/json",
        },
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=20) as resp:
        return json.loads(resp.read().decode("utf-8"))


def download_artifact(url: str) -> bytes:
    with urllib.request.urlopen(url, timeout=15) as resp:
        return resp.read()


def emit_single_document(
    message: Dict[str, Any],
    *,
    conn: Any,
    s3_client: Any,
    nubefact_token: str,
    nubefact_url: str,
    emitter: Callable[[Dict[str, Any], str, str], Dict[str, Any]] = call_nubefact_emit,
    downloader: Callable[[str], bytes] = download_artifact,
) -> Dict[str, Any]:
    pedido_id = int(message["pedido_id"])
    tipo = str(message.get("tipo") or "BOLETA").upper()
    identidad = str(message.get("identidad_fiscal") or f"{tipo}:pedido:{pedido_id}")
    bucket = os.environ["DOCS_BUCKET"]
    prefix = "guias" if tipo == "GRE" else "comprobantes"

    cur = conn.cursor()
    try:
        cur.execute(
            """
            INSERT INTO documentos_fiscales (pedido_id, tipo, identidad_fiscal, estado)
            VALUES (%s, %s, %s, 'PENDIENTE')
            ON CONFLICT (identidad_fiscal) DO NOTHING
            """,
            (pedido_id, tipo, identidad),
        )
        cur.execute(
            """
            SELECT id, estado, serie, numero, s3_pdf_key
            FROM documentos_fiscales
            WHERE identidad_fiscal = %s
            FOR UPDATE
            """,
            (identidad,),
        )
        doc_id, current_state, serie, numero, existing_pdf = cur.fetchone()

        if current_state == "ACEPTADO" and existing_pdf:
            conn.commit()
            return {"outcome": "already_emitted", "doc_id": doc_id, "identidad_fiscal": identidad}

        # Marcar INCIERTO antes de la llamada externa para que L08 consulte antes de reemitir
        cur.execute(
            """
            UPDATE documentos_fiscales
            SET estado = 'INCIERTO', intentos = intentos + 1, actualizado_en = NOW()
            WHERE id = %s
            """,
            (doc_id,),
        )
        conn.commit()

        result = emitter(message.get("nubefact_payload") or message, nubefact_token, nubefact_url)
        serie_out = str(result.get("serie") or serie or "B001")
        numero_out = str(result.get("numero") or numero or doc_id)
        accepted = bool(result.get("aceptada_por_sunat", True)) and not result.get("errors")

        keys: Dict[str, Optional[str]] = {"pdf": None, "xml": None, "cdr": None}
        artifact_urls = {
            "pdf": (result.get("enlace_del_pdf"), "application/pdf"),
            "xml": (result.get("enlace_del_xml"), "application/xml"),
            "cdr": (result.get("enlace_del_cdr"), "application/zip"),
        }
        for ext, (url, content_type) in artifact_urls.items():
            if not url:
                continue
            key = f"{prefix}/{serie_out}-{numero_out}.{ext}"
            s3_client.put_object(
                Bucket=bucket,
                Key=key,
                Body=downloader(url),
                ContentType=content_type,
                ServerSideEncryption="aws:kms",
            )
            keys[ext] = key

        final_state = "ACEPTADO" if accepted else "RECHAZADO"
        cur.execute(
            """
            UPDATE documentos_fiscales
            SET estado = %s,
                serie = %s,
                numero = %s,
                s3_pdf_key = COALESCE(%s, s3_pdf_key),
                s3_xml_key = COALESCE(%s, s3_xml_key),
                s3_cdr_key = COALESCE(%s, s3_cdr_key),
                ultimo_error = %s,
                actualizado_en = NOW()
            WHERE id = %s
            """,
            (
                final_state,
                serie_out,
                numero_out,
                keys["pdf"],
                keys["xml"],
                keys["cdr"],
                str(result.get("errors") or "") or None,
                doc_id,
            ),
        )
        conn.commit()
        return {
            "outcome": final_state.lower(),
            "doc_id": doc_id,
            "serie": serie_out,
            "numero": numero_out,
            "keys": keys,
        }
    except Exception:
        conn.rollback()
        raise
    finally:
        cur.close()


def process_sqs_batch(
    event: Dict[str, Any],
    *,
    db_connector: Callable[[], Any] = open_db_connection,
    secret_loader: Callable[[str], Dict[str, Any]] = load_secret,
    s3_client: Any = None,
    emitter: Callable[[Dict[str, Any], str, str], Dict[str, Any]] = call_nubefact_emit,
    downloader: Callable[[str], bytes] = download_artifact,
) -> Dict[str, Any]:
    records = event.get("Records") or []
    if not records:
        return {"batchItemFailures": []}

    secret = secret_loader(os.environ["NUBEFACT_SECRET_ARN"])
    token = secret.get("token") or ""
    api_url = secret.get("url") or NUBEFACT_API_URL
    if s3_client is None:
        import boto3

        s3 = boto3.client("s3")
    else:
        s3 = s3_client

    failures: List[Dict[str, str]] = []
    conn = db_connector()
    try:
        for record in records:
            message_id = str(record.get("messageId") or "")
            try:
                body = json.loads(record.get("body") or "{}")
                emit_single_document(
                    body,
                    conn=conn,
                    s3_client=s3,
                    nubefact_token=token,
                    nubefact_url=api_url,
                    emitter=emitter,
                    downloader=downloader,
                )
            except Exception as exc:
                logger.exception("Error procesando documento fiscal messageId=%s: %s", message_id, exc)
                if message_id:
                    failures.append({"itemIdentifier": message_id})
    finally:
        conn.close()

    return {"batchItemFailures": failures}


def handler(event: Dict[str, Any], context: Any) -> Dict[str, Any]:
    return process_sqs_batch(event or {})
