"""
L06 - publicar-outbox
Disparador: EventBridge Scheduler T06 (rate 1 minute, unico publicador Outbox).
Responsabilidad:
  1. Reclamar eventos pendientes/reintentables de outbox_eventos por lease (SKIP LOCKED).
  2. Publicar en lotes SQS <= 10 hacia q-comprobantes o q-notificaciones.
  3. Cortar procesamiento antes de los 35 s para respetar el timeout de 45 s.
  4. Marcar PUBLICADO o reprogramar con backoff exponencial si falla el envio.
"""

from __future__ import annotations

import json
import logging
import os
import ssl
import time
from collections import defaultdict
from typing import Any, Callable, Dict, List

FUNCTION_ID = "L06"
FUNCTION_ROLE = "publicar-outbox"
MAX_RUNTIME_SECONDS = float(os.getenv("OUTBOX_MAX_RUNTIME_SECONDS", "35"))
MAX_SQS_BATCH_SIZE = 10

logger = logging.getLogger(FUNCTION_ID)
logger.setLevel(os.getenv("LOG_LEVEL", "INFO"))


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


def resolve_queue_url(destino: str) -> str:
    dest = str(destino or "").upper()
    if dest == "COMPROBANTES":
        return os.environ["SQS_COMPROBANTES_URL"]
    if dest == "NOTIFICACIONES":
        return os.environ["SQS_NOTIFICACIONES_URL"]
    raise ValueError(f"Destino Outbox no soportado: {destino}")


def claim_outbox_batch(conn: Any, batch_size: int) -> List[Dict[str, Any]]:
    size = max(1, min(int(batch_size), MAX_SQS_BATCH_SIZE))
    cur = conn.cursor()
    try:
        cur.execute(
            """
            WITH claimed AS (
                SELECT id
                FROM outbox_eventos
                WHERE estado IN ('PENDIENTE', 'REINTENTO')
                  AND proximo_intento_en <= NOW()
                  AND (lease_hasta IS NULL OR lease_hasta < NOW())
                ORDER BY creado_en ASC
                LIMIT %s
                FOR UPDATE SKIP LOCKED
            )
            UPDATE outbox_eventos o
            SET lease_hasta = NOW() + INTERVAL '60 seconds',
                actualizado_en = NOW()
            FROM claimed
            WHERE o.id = claimed.id
            RETURNING o.id, o.event_id, o.destino, o.tipo_evento, o.payload, o.intentos
            """,
            (size,),
        )
        rows = cur.fetchall()
        conn.commit()
        return [
            {
                "id": r[0],
                "event_id": str(r[1]),
                "destino": str(r[2]),
                "tipo_evento": str(r[3]),
                "payload": r[4] if isinstance(r[4], dict) else json.loads(r[4] or "{}"),
                "intentos": int(r[5]),
            }
            for r in rows
        ]
    except Exception:
        conn.rollback()
        raise
    finally:
        cur.close()


def finalize_outbox_results(
    conn: Any,
    *,
    published: List[Dict[str, Any]],
    failed: List[Dict[str, Any]],
) -> None:
    cur = conn.cursor()
    try:
        for item in published:
            cur.execute(
                """
                UPDATE outbox_eventos
                SET estado = 'PUBLICADO',
                    sqs_message_id = %s,
                    lease_hasta = NULL,
                    actualizado_en = NOW()
                WHERE id = %s
                """,
                (item["sqs_message_id"], item["id"]),
            )
        for item in failed:
            next_attempt = int(item["intentos"]) + 1
            backoff_seconds = min(300, 15 * (2 ** min(next_attempt, 5)))
            cur.execute(
                """
                UPDATE outbox_eventos
                SET estado = 'REINTENTO',
                    intentos = %s,
                    proximo_intento_en = NOW() + (%s || ' seconds')::interval,
                    lease_hasta = NULL,
                    actualizado_en = NOW()
                WHERE id = %s
                """,
                (next_attempt, backoff_seconds, item["id"]),
            )
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        cur.close()


def publish_outbox(
    event: Dict[str, Any],
    *,
    db_connector: Callable[[], Any] = open_db_connection,
    sqs_client: Any = None,
    clock: Callable[[], float] = time.monotonic,
    max_runtime: float = MAX_RUNTIME_SECONDS,
) -> Dict[str, Any]:
    batch_size = min(int(os.getenv("OUTBOX_BATCH_SIZE", "10")), MAX_SQS_BATCH_SIZE)
    if sqs_client is None:
        import boto3

        sqs = boto3.client("sqs")
    else:
        sqs = sqs_client
    started = clock()

    total_published = 0
    total_failed = 0
    batches = 0

    conn = db_connector()
    try:
        while (clock() - started) < max_runtime:
            items = claim_outbox_batch(conn, batch_size)
            if not items:
                break
            batches += 1

            by_dest: Dict[str, List[Dict[str, Any]]] = defaultdict(list)
            for item in items:
                by_dest[item["destino"]].append(item)

            published_items: List[Dict[str, Any]] = []
            failed_items: List[Dict[str, Any]] = []

            for destino, group in by_dest.items():
                queue_url = resolve_queue_url(destino)
                id_map = {str(it["id"]): it for it in group}
                entries = [
                    {
                        "Id": str(it["id"]),
                        "MessageBody": json.dumps(
                            {
                                "event_id": it["event_id"],
                                "tipo_evento": it["tipo_evento"],
                                **it["payload"],
                            }
                        ),
                    }
                    for it in group
                ]
                resp = sqs.send_message_batch(QueueUrl=queue_url, Entries=entries)
                for ok in resp.get("Successful", []):
                    row = id_map[str(ok["Id"])]
                    published_items.append(
                        {"id": row["id"], "sqs_message_id": ok.get("MessageId", "")}
                    )
                for err in resp.get("Failed", []):
                    failed_items.append(id_map[str(err["Id"])])

            finalize_outbox_results(conn, published=published_items, failed=failed_items)
            total_published += len(published_items)
            total_failed += len(failed_items)

            if len(items) < batch_size:
                break
    finally:
        conn.close()

    return {
        "function": FUNCTION_ID,
        "batches": batches,
        "published": total_published,
        "failed": total_failed,
    }


def handler(event: Dict[str, Any], context: Any) -> Dict[str, Any]:
    return publish_outbox(event or {})
