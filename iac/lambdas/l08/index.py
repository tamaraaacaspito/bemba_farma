"""
L08 - conciliar-fiscal
Disparador: EventBridge Scheduler T08 (rate 5 minutes).
Responsabilidad:
  1. Consultar documentos fiscales INCIERTO/PENDIENTE priorizando GRE y mayor antiguedad.
  2. Cortar procesamiento antes de los 105 s para respetar el timeout de 120 s.
  3. Consultar estado en Nubefact por identidad fiscal ANTES de cualquier reemision.
  4. Recuperar PDF/XML/CDR faltantes a S3 sin reemitir; alertar si antiguedad > 15 min.
"""

from __future__ import annotations

import json
import logging
import os
import ssl
import time
import urllib.request
from typing import Any, Callable, Dict, List

FUNCTION_ID = "L08"
FUNCTION_ROLE = "conciliar-fiscal"
MAX_RUNTIME_SECONDS = float(os.getenv("CONCILIAR_FISCAL_MAX_RUNTIME_SECONDS", "105"))
STALE_ALERT_MINUTES = 15
NUBEFACT_QUERY_URL = os.getenv("NUBEFACT_QUERY_URL", "https://api.nubefact.com/api/v1/query")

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


def query_nubefact_status(
    identidad_fiscal: str,
    tipo: str,
    serie: str,
    numero: str,
    token: str,
    query_url: str = NUBEFACT_QUERY_URL,
) -> Dict[str, Any]:
    body = {
        "operacion": "consultar_comprobante",
        "identidad_fiscal": identidad_fiscal,
        "tipo": tipo,
        "serie": serie,
        "numero": numero,
    }
    req = urllib.request.Request(
        query_url,
        data=json.dumps(body).encode("utf-8"),
        headers={
            "Authorization": f"Token token={token}",
            "Content-Type": "application/json",
            "Accept": "application/json",
        },
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=15) as resp:
        return json.loads(resp.read().decode("utf-8"))


def download_artifact(url: str) -> bytes:
    with urllib.request.urlopen(url, timeout=15) as resp:
        return resp.read()


def reconcile_fiscal_documents(
    event: Dict[str, Any],
    *,
    db_connector: Callable[[], Any] = open_db_connection,
    secret_loader: Callable[[str], Dict[str, Any]] = load_secret,
    s3_client: Any = None,
    status_querier: Callable[[str, str, str, str, str, str], Dict[str, Any]] = query_nubefact_status,
    downloader: Callable[[str], bytes] = download_artifact,
    clock: Callable[[], float] = time.monotonic,
    max_runtime: float = MAX_RUNTIME_SECONDS,
) -> Dict[str, Any]:
    secret = secret_loader(os.environ["NUBEFACT_SECRET_ARN"])
    token = secret.get("token") or ""
    query_url = secret.get("query_url") or NUBEFACT_QUERY_URL
    bucket = os.environ["DOCS_BUCKET"]
    if s3_client is None:
        import boto3

        s3 = boto3.client("s3")
    else:
        s3 = s3_client
    started = clock()

    reconciled = 0
    recovered_files = 0
    stale_alerts: List[str] = []

    conn = db_connector()
    cur = conn.cursor()
    try:
        # Priorizar GRE primero y luego por antiguedad (regla V6)
        cur.execute(
            """
            SELECT id, tipo, identidad_fiscal, serie, numero, estado,
                   s3_pdf_key, s3_xml_key, s3_cdr_key,
                   EXTRACT(EPOCH FROM (NOW() - creado_en)) / 60.0 AS age_minutes
            FROM documentos_fiscales
            WHERE estado IN ('INCIERTO', 'PENDIENTE')
               OR (estado = 'ACEPTADO' AND (s3_pdf_key IS NULL OR s3_xml_key IS NULL))
            ORDER BY CASE WHEN tipo = 'GRE' THEN 0 ELSE 1 END, creado_en ASC
            LIMIT 25
            FOR UPDATE SKIP LOCKED
            """
        )
        rows = cur.fetchall()

        for (
            doc_id,
            tipo,
            identidad,
            serie,
            numero,
            estado,
            pdf_key,
            xml_key,
            cdr_key,
            age_minutes,
        ) in rows:
            if (clock() - started) >= max_runtime:
                break

            result = status_querier(
                str(identidad), str(tipo), str(serie or ""), str(numero or ""), token, query_url
            )
            prefix = "guias" if str(tipo).upper() == "GRE" else "comprobantes"
            serie_out = str(result.get("serie") or serie or "B001")
            numero_out = str(result.get("numero") or numero or doc_id)

            new_pdf = pdf_key
            new_xml = xml_key
            new_cdr = cdr_key

            for ext, current_key, url_field, ctype in (
                ("pdf", pdf_key, "enlace_del_pdf", "application/pdf"),
                ("xml", xml_key, "enlace_del_xml", "application/xml"),
                ("cdr", cdr_key, "enlace_del_cdr", "application/zip"),
            ):
                if current_key or not result.get(url_field):
                    continue
                target_key = f"{prefix}/{serie_out}-{numero_out}.{ext}"
                s3.put_object(
                    Bucket=bucket,
                    Key=target_key,
                    Body=downloader(result[url_field]),
                    ContentType=ctype,
                    ServerSideEncryption="aws:kms",
                )
                recovered_files += 1
                if ext == "pdf":
                    new_pdf = target_key
                elif ext == "xml":
                    new_xml = target_key
                else:
                    new_cdr = target_key

            if result.get("aceptada_por_sunat"):
                next_state = "ACEPTADO"
            elif result.get("rechazada"):
                next_state = "RECHAZADO"
            else:
                next_state = estado

            if next_state != "ACEPTADO" and float(age_minutes or 0) > STALE_ALERT_MINUTES:
                stale_alerts.append(str(identidad))
                logger.warning(
                    "ALERTA_FISCAL_DEMORA identidad=%s tipo=%s edad_min=%.1f",
                    identidad,
                    tipo,
                    float(age_minutes),
                )

            cur.execute(
                """
                UPDATE documentos_fiscales
                SET estado = %s,
                    serie = %s,
                    numero = %s,
                    s3_pdf_key = %s,
                    s3_xml_key = %s,
                    s3_cdr_key = %s,
                    actualizado_en = NOW()
                WHERE id = %s
                """,
                (next_state, serie_out, numero_out, new_pdf, new_xml, new_cdr, doc_id),
            )
            reconciled += 1

        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        cur.close()
        conn.close()

    return {
        "function": FUNCTION_ID,
        "reconciled": reconciled,
        "recovered_files": recovered_files,
        "stale_alerts": stale_alerts,
    }


def handler(event: Dict[str, Any], context: Any) -> Dict[str, Any]:
    return reconcile_fiscal_documents(event or {})
