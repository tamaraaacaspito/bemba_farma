"""
L02 - generar-reportes
Disparador: EventBridge Scheduler T02 (02:00 America/Lima).
Responsabilidad:
  Generar reportes diarios particionados por fecha y sucursal desde PostgreSQL
  y almacenarlos cifrados con KMS en s3://<DOCS_BUCKET>/reportes/YYYY/MM/DD/.
"""

from __future__ import annotations

import csv
import io
import json
import logging
import os
import ssl
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional

FUNCTION_ID = "L02"
FUNCTION_ROLE = "generar-reportes"
LIMA_TZ = timezone(timedelta(hours=-5))

logger = logging.getLogger(FUNCTION_ID)
logger.setLevel(os.getenv("LOG_LEVEL", "INFO"))


def resolve_report_date(event: Optional[Dict[str, Any]], now_utc: Optional[datetime] = None) -> str:
    requested = (event or {}).get("date")
    if requested:
        datetime.strptime(str(requested), "%Y-%m-%d")
        return str(requested)
    ref = (now_utc or datetime.now(timezone.utc)).astimezone(LIMA_TZ)
    return (ref - timedelta(days=1)).strftime("%Y-%m-%d")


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


def query_daily_summary(conn: Any, report_date: str) -> List[Dict[str, Any]]:
    cur = conn.cursor()
    try:
        cur.execute(
            """
            SELECT
                COALESCE(sucursal_id, 1) AS sucursal_id,
                COUNT(*) AS total_pagos_aprobados,
                COALESCE(SUM(monto), 0) AS total_ingresos
            FROM pagos_intentos
            WHERE estado = 'APROBADO'
              AND DATE(actualizado_en AT TIME ZONE 'America/Lima') = %s
            GROUP BY COALESCE(sucursal_id, 1)
            ORDER BY sucursal_id
            """,
            (report_date,),
        )
        rows = cur.fetchall()
        return [
            {
                "fecha": report_date,
                "sucursal_id": int(r[0]),
                "total_pagos_aprobados": int(r[1]),
                "total_ingresos": float(r[2]),
            }
            for r in rows
        ]
    finally:
        cur.close()


def render_csv(rows: List[Dict[str, Any]]) -> str:
    fieldnames = ["fecha", "sucursal_id", "total_pagos_aprobados", "total_ingresos"]
    buf = io.StringIO()
    writer = csv.DictWriter(buf, fieldnames=fieldnames)
    writer.writeheader()
    for row in rows:
        writer.writerow(row)
    return buf.getvalue()


def generate_and_store_reports(
    event: Dict[str, Any],
    *,
    db_connector: Callable[[], Any] = open_db_connection,
    s3_client: Any = None,
    now_utc: Optional[datetime] = None,
) -> Dict[str, Any]:
    report_date = resolve_report_date(event, now_utc=now_utc)
    yyyy, mm, dd = report_date.split("-")
    bucket = os.environ["DOCS_BUCKET"]

    conn = db_connector()
    try:
        rows = query_daily_summary(conn, report_date)
    finally:
        conn.close()

    csv_body = render_csv(rows).encode("utf-8")
    json_payload = {
        "function": FUNCTION_ID,
        "fecha": report_date,
        "sucursales": len(rows),
        "filas": rows,
    }
    json_body = json.dumps(json_payload, indent=2).encode("utf-8")

    csv_key = f"reportes/{yyyy}/{mm}/{dd}/resumen-{report_date}.csv"
    json_key = f"reportes/{yyyy}/{mm}/{dd}/resumen-{report_date}.json"

    if s3_client is None:
        import boto3

        s3 = boto3.client("s3")
    else:
        s3 = s3_client
    s3.put_object(
        Bucket=bucket,
        Key=csv_key,
        Body=csv_body,
        ContentType="text/csv; charset=utf-8",
        ServerSideEncryption="aws:kms",
    )
    s3.put_object(
        Bucket=bucket,
        Key=json_key,
        Body=json_body,
        ContentType="application/json",
        ServerSideEncryption="aws:kms",
    )

    logger.info("Reporte %s generado (%d sucursales) en %s", report_date, len(rows), csv_key)
    return {
        "status": "ok",
        "function": FUNCTION_ID,
        "fecha": report_date,
        "rows": len(rows),
        "keys": [csv_key, json_key],
    }


def handler(event: Dict[str, Any], context: Any) -> Dict[str, Any]:
    return generate_and_store_reports(event or {})
