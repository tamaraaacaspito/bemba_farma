"""
L07 - conciliar-pagos
Disparador: EventBridge Scheduler T07 (rate 1 minute).
Responsabilidad:
  1. Reclamar lotes de pagos INCIERTO/PENDIENTE y reembolsos AUTORIZADO por lease.
  2. Cortar procesamiento antes de los 35 s para respetar el timeout de 45 s.
  3. Consultar estado canonico en Mercado Pago antes de confirmar o repetir reembolsos.
  4. Reservar saldo reembolsable atomicamente (confirmado + pendiente <= monto pago)
     y ejecutar reembolsos con X-Idempotency-Key deterministica.
"""

from __future__ import annotations

import json
import logging
import os
import ssl
import time
import urllib.request
from typing import Any, Callable, Dict, List

FUNCTION_ID = "L07"
FUNCTION_ROLE = "conciliar-pagos"
MAX_RUNTIME_SECONDS = float(os.getenv("CONCILIAR_PAGOS_MAX_RUNTIME_SECONDS", "35"))
MERCADOPAGO_API_BASE = os.getenv("MERCADOPAGO_API_BASE", "https://api.mercadopago.com")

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


def fetch_mercadopago_payment(payment_id: str, access_token: str) -> Dict[str, Any]:
    url = f"{MERCADOPAGO_API_BASE.rstrip('/')}/v1/payments/{payment_id}"
    req = urllib.request.Request(
        url,
        headers={"Authorization": f"Bearer {access_token}", "Accept": "application/json"},
        method="GET",
    )
    with urllib.request.urlopen(req, timeout=8) as resp:
        return json.loads(resp.read().decode("utf-8"))


def execute_mercadopago_refund(
    payment_id: str, amount: float, idempotency_key: str, access_token: str
) -> Dict[str, Any]:
    url = f"{MERCADOPAGO_API_BASE.rstrip('/')}/v1/payments/{payment_id}/refunds"
    req = urllib.request.Request(
        url,
        data=json.dumps({"amount": round(float(amount), 2)}).encode("utf-8"),
        headers={
            "Authorization": f"Bearer {access_token}",
            "X-Idempotency-Key": idempotency_key,
            "Content-Type": "application/json",
            "Accept": "application/json",
        },
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=10) as resp:
        return json.loads(resp.read().decode("utf-8"))


def invalidate_redis_keys(keys: List[str]) -> None:
    if not keys or not os.getenv("REDIS_HOST"):
        return
    try:
        import redis  # type: ignore
    except ImportError:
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


def reconcile_payments_and_refunds(
    event: Dict[str, Any],
    *,
    db_connector: Callable[[], Any] = open_db_connection,
    secret_loader: Callable[[str], Dict[str, Any]] = load_secret,
    payment_fetcher: Callable[[str, str], Dict[str, Any]] = fetch_mercadopago_payment,
    refund_executor: Callable[[str, float, str, str], Dict[str, Any]] = execute_mercadopago_refund,
    cache_invalidator: Callable[[List[str]], None] = invalidate_redis_keys,
    clock: Callable[[], float] = time.monotonic,
    max_runtime: float = MAX_RUNTIME_SECONDS,
) -> Dict[str, Any]:
    secret = secret_loader(os.environ["PAYMENT_SECRET_ARN"])
    access_token = secret.get("access_token") or secret.get("api_key") or ""
    started = clock()

    reconciled_payments = 0
    completed_refunds = 0
    rejected_refunds = 0
    cache_keys: List[str] = []

    conn = db_connector()
    cur = conn.cursor()
    try:
        # 1. Conciliar pagos inciertos o pendientes antiguos
        cur.execute(
            """
            SELECT id, pedido_id, externo_id, monto, estado
            FROM pagos_intentos
            WHERE estado IN ('INCIERTO', 'PENDIENTE')
              AND (lease_hasta IS NULL OR lease_hasta < NOW())
            ORDER BY creado_en ASC
            LIMIT 20
            FOR UPDATE SKIP LOCKED
            """
        )
        pending_payments = cur.fetchall()

        for pago_id, pedido_id, externo_id, _monto, _estado in pending_payments:
            if (clock() - started) >= max_runtime:
                break
            canonical = payment_fetcher(str(externo_id), access_token)
            mp_status = str(canonical.get("status", "")).lower()
            if mp_status == "approved":
                cur.execute(
                    "UPDATE pagos_intentos SET estado = 'APROBADO', lease_hasta = NULL, actualizado_en = NOW() WHERE id = %s",
                    (pago_id,),
                )
                cache_keys.append(f"pedido:{pedido_id}")
                reconciled_payments += 1
            elif mp_status in ("rejected", "cancelled"):
                cur.execute(
                    "UPDATE pagos_intentos SET estado = 'RECHAZADO', lease_hasta = NULL, actualizado_en = NOW() WHERE id = %s",
                    (pago_id,),
                )
                cache_keys.append(f"pedido:{pedido_id}")
                reconciled_payments += 1

        # 2. Ejecutar reembolsos durables autorizados respetando saldo reembolsable
        cur.execute(
            """
            SELECT r.id, r.pago_intento_id, r.pedido_id, r.idempotency_key, r.monto,
                   p.externo_id, p.monto AS monto_pagado
            FROM reembolsos r
            JOIN pagos_intentos p ON p.id = r.pago_intento_id
            WHERE r.estado = 'AUTORIZADO'
              AND (r.lease_hasta IS NULL OR r.lease_hasta < NOW())
            ORDER BY r.creado_en ASC
            LIMIT 20
            FOR UPDATE OF r SKIP LOCKED
            """
        )
        pending_refunds = cur.fetchall()

        for refund_id, pago_id, pedido_id, idem_key, monto, externo_id, monto_pagado in pending_refunds:
            if (clock() - started) >= max_runtime:
                break

            cur.execute(
                """
                SELECT COALESCE(SUM(monto), 0)
                FROM reembolsos
                WHERE pago_intento_id = %s
                  AND estado IN ('COMPLETADO', 'EN_PROCESO')
                  AND id <> %s
                """,
                (pago_id, refund_id),
            )
            already_committed = float(cur.fetchone()[0])

            if round(already_committed + float(monto), 2) > round(float(monto_pagado), 2):
                cur.execute(
                    "UPDATE reembolsos SET estado = 'FALLIDO', lease_hasta = NULL, actualizado_en = NOW() WHERE id = %s",
                    (refund_id,),
                )
                rejected_refunds += 1
                continue

            resp = refund_executor(str(externo_id), float(monto), str(idem_key), access_token)
            ext_refund_id = str(resp.get("id") or idem_key)
            cur.execute(
                """
                UPDATE reembolsos
                SET estado = 'COMPLETADO',
                    externo_refund_id = %s,
                    intentos = intentos + 1,
                    lease_hasta = NULL,
                    actualizado_en = NOW()
                WHERE id = %s
                """,
                (ext_refund_id, refund_id),
            )
            cache_keys.append(f"pedido:{pedido_id}")
            completed_refunds += 1

        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        cur.close()
        conn.close()

    if cache_keys:
        cache_invalidator(sorted(set(cache_keys)))

    return {
        "function": FUNCTION_ID,
        "reconciled_payments": reconciled_payments,
        "completed_refunds": completed_refunds,
        "rejected_refunds": rejected_refunds,
    }


def handler(event: Dict[str, Any], context: Any) -> Dict[str, Any]:
    return reconcile_payments_and_refunds(event or {})
