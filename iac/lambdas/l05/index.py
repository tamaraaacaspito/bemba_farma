"""
L05 - liberar-reservas
Disparador: EventBridge Scheduler T05 (rate 1 minute).
Responsabilidad:
  1. Bloquear reservas ACTIVA expiradas con FOR UPDATE SKIP LOCKED.
  2. Si existe un pago PENDIENTE/INCIERTO para el pedido, delegar a L07 sin liberar stock.
  3. Marcar atomicamente la reserva como EXPIRADA, devolver stock en SQL e invalidar Redis.
"""

from __future__ import annotations

import logging
import os
import ssl
from typing import Any, Callable, Dict, List

FUNCTION_ID = "L05"
FUNCTION_ROLE = "liberar-reservas"
BATCH_LIMIT = int(os.getenv("RESERVAS_BATCH_LIMIT", "50"))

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


def invalidate_redis_keys(keys: List[str]) -> None:
    if not keys or not os.getenv("REDIS_HOST"):
        return
    try:
        import redis  # type: ignore
    except ImportError:
        logger.info("Cliente redis no empaquetado; se omite invalidacion directa.")
        return

    client = redis.Redis(
        host=os.environ["REDIS_HOST"],
        port=int(os.getenv("REDIS_PORT", "6379")),
        ssl=os.getenv("REDIS_TLS", "true").lower() == "true",
        socket_timeout=2,
    )
    try:
        client.delete(*keys)
    finally:
        client.close()


def release_expired_reservations(
    conn: Any, *, batch_limit: int = BATCH_LIMIT
) -> Dict[str, Any]:
    cur = conn.cursor()
    released = 0
    delegated_to_l07 = 0
    cache_keys: List[str] = []

    try:
        cur.execute(
            """
            SELECT r.id, r.pedido_id, r.producto_id, r.cantidad
            FROM reservas_stock r
            WHERE r.estado = 'ACTIVA'
              AND r.expira_en <= NOW()
            ORDER BY r.expira_en ASC
            LIMIT %s
            FOR UPDATE SKIP LOCKED
            """,
            (batch_limit,),
        )
        rows = cur.fetchall()

        for reserva_id, pedido_id, producto_id, cantidad in rows:
            cur.execute(
                """
                SELECT COUNT(*)
                FROM pagos_intentos
                WHERE pedido_id = %s AND estado IN ('PENDIENTE', 'INCIERTO')
                """,
                (pedido_id,),
            )
            uncertain_payments = int(cur.fetchone()[0])

            if uncertain_payments > 0:
                cur.execute(
                    """
                    UPDATE pagos_intentos
                    SET estado = 'INCIERTO', actualizado_en = NOW()
                    WHERE pedido_id = %s AND estado = 'PENDIENTE'
                    """,
                    (pedido_id,),
                )
                delegated_to_l07 += 1
                continue

            cur.execute(
                """
                UPDATE reservas_stock
                SET estado = 'EXPIRADA', actualizado_en = NOW()
                WHERE id = %s AND estado = 'ACTIVA'
                """,
                (reserva_id,),
            )
            cur.execute(
                """
                UPDATE productos
                SET stock_actual = stock_actual + %s
                WHERE id = %s
                """,
                (cantidad, producto_id),
            )
            released += 1
            cache_keys.append(f"producto:{producto_id}:stock")

        conn.commit()
        return {
            "function": FUNCTION_ID,
            "checked": len(rows),
            "released": released,
            "delegated_to_l07": delegated_to_l07,
            "cache_keys": sorted(set(cache_keys)),
        }
    except Exception:
        conn.rollback()
        raise
    finally:
        cur.close()


def run_job(
    event: Dict[str, Any],
    *,
    db_connector: Callable[[], Any] = open_db_connection,
    cache_invalidator: Callable[[List[str]], None] = invalidate_redis_keys,
) -> Dict[str, Any]:
    conn = db_connector()
    try:
        result = release_expired_reservations(conn)
    finally:
        conn.close()

    keys = result.pop("cache_keys", [])
    if keys:
        cache_invalidator(keys)

    logger.info(
        "L05 completado: checked=%d released=%d delegated=%d",
        result["checked"],
        result["released"],
        result["delegated_to_l07"],
    )
    return result


def handler(event: Dict[str, Any], context: Any) -> Dict[str, Any]:
    return run_job(event or {})
