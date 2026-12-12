"""
L01 - procesar-webhook-pago
Disparador: API Gateway POST /webhooks/pagos (sin JWT; firma HMAC x-signature).
Responsabilidad:
  1. Validar firma HMAC-SHA256 (x-signature: ts=...,v1=...) y ventana anti-replay.
  2. Consultar estado canonico del pago en Mercado Pago (nunca confiar solo en el body).
  3. Confirmar atomicamente en PostgreSQL (via RDS Proxy IAM) pedido/pago/reserva/outbox;
     si el pago llega sin stock o excedente, registrar reembolso durable para L07.
  4. Invalidar cache de stock en Redis cuando corresponda y responder 200 solo tras commit.
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import logging
import os
import ssl
import time
import urllib.error
import urllib.request
from typing import Any, Callable, Dict, Optional, Tuple

FUNCTION_ID = "L01"
FUNCTION_ROLE = "procesar-webhook-pago"
REPLAY_WINDOW_SECONDS = int(os.getenv("WEBHOOK_REPLAY_WINDOW_SECONDS", "300"))
MERCADOPAGO_API_BASE = os.getenv("MERCADOPAGO_API_BASE", "https://api.mercadopago.com")

logger = logging.getLogger(FUNCTION_ID)
logger.setLevel(os.getenv("LOG_LEVEL", "INFO"))

_SECRET_CACHE: Dict[str, Dict[str, Any]] = {}


def _response(status_code: int, body: Dict[str, Any]) -> Dict[str, Any]:
    return {
        "statusCode": status_code,
        "headers": {"Content-Type": "application/json"},
        "body": json.dumps(body),
    }


def _get_header(headers: Dict[str, Any], name: str) -> str:
    target = name.lower()
    for key, value in (headers or {}).items():
        if str(key).lower() == target and value is not None:
            return str(value)
    return ""


def parse_signature_header(header_value: str) -> Tuple[Optional[int], Optional[str]]:
    parts: Dict[str, str] = {}
    for segment in (header_value or "").split(","):
        if "=" not in segment:
            continue
        k, v = segment.split("=", 1)
        parts[k.strip().lower()] = v.strip()
    ts_raw = parts.get("ts")
    v1 = parts.get("v1")
    if not ts_raw or not v1 or not ts_raw.isdigit():
        return None, None
    return int(ts_raw), v1


def verify_webhook_signature(
    *,
    signature_header: str,
    request_id: str,
    data_id: str,
    signing_secret: str,
    now_ts: Optional[int] = None,
    replay_window: int = REPLAY_WINDOW_SECONDS,
) -> Tuple[bool, str]:
    ts, provided_v1 = parse_signature_header(signature_header)
    if ts is None or not provided_v1:
        return False, "missing_or_malformed_signature"

    current = int(time.time()) if now_ts is None else int(now_ts)
    if abs(current - ts) > replay_window:
        return False, "expired_timestamp"

    manifest = f"id:{data_id};request-id:{request_id};ts:{ts};"
    expected_v1 = hmac.new(
        signing_secret.encode("utf-8"),
        manifest.encode("utf-8"),
        hashlib.sha256,
    ).hexdigest()

    if not hmac.compare_digest(expected_v1, provided_v1.lower()):
        return False, "invalid_signature"
    return True, "ok"


def load_secret(secret_arn: str, secrets_client: Any = None) -> Dict[str, Any]:
    if not secret_arn:
        raise ValueError("secret_arn requerido")
    if secret_arn in _SECRET_CACHE:
        return _SECRET_CACHE[secret_arn]
    if secrets_client is None:
        import boto3

        client = boto3.client("secretsmanager")
    else:
        client = secrets_client
    resp = client.get_secret_value(SecretId=secret_arn)
    raw = resp.get("SecretString") or "{}"
    parsed = json.loads(raw)
    _SECRET_CACHE[secret_arn] = parsed
    return parsed


def fetch_mercadopago_payment(payment_id: str, access_token: str) -> Dict[str, Any]:
    url = f"{MERCADOPAGO_API_BASE.rstrip('/')}/v1/payments/{payment_id}"
    req = urllib.request.Request(
        url,
        headers={
            "Authorization": f"Bearer {access_token}",
            "Accept": "application/json",
        },
        method="GET",
    )
    with urllib.request.urlopen(req, timeout=8) as resp:
        return json.loads(resp.read().decode("utf-8"))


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


def invalidate_redis_keys(keys: list[str]) -> None:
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


def reconcile_payment_in_sql(
    conn: Any,
    *,
    external_payment_id: str,
    event_id: str,
    canonical_payment: Dict[str, Any],
) -> Dict[str, Any]:
    """
    Confirma idempotentemente el pago en PostgreSQL.
    Regla V6: un pedido = una confirmacion comercial; pago tardio sin stock o
    excedente genera reembolso durable preautorizado para L07.
    """
    status = str(canonical_payment.get("status", "")).lower()
    amount = float(canonical_payment.get("transaction_amount") or 0)
    currency = str(canonical_payment.get("currency_id") or "PEN").upper()
    external_ref = str(canonical_payment.get("external_reference") or "")

    cur = conn.cursor()
    try:
        cur.execute(
            """
            SELECT id, pedido_id, monto, moneda, estado
            FROM pagos_intentos
            WHERE externo_id = %s
            FOR UPDATE
            """,
            (external_payment_id,),
        )
        row = cur.fetchone()
        if not row:
            return {"outcome": "ignored_unknown_payment", "external_payment_id": external_payment_id}

        pago_id, pedido_id, expected_amount, expected_currency, current_state = row
        if current_state == "APROBADO":
            return {"outcome": "already_confirmed", "pago_id": pago_id, "pedido_id": pedido_id}

        if status != "approved":
            next_state = "RECHAZADO" if status in ("rejected", "cancelled") else "PENDIENTE"
            cur.execute(
                """
                UPDATE pagos_intentos
                SET estado = %s, evento_ultimo_id = %s, actualizado_en = NOW()
                WHERE id = %s
                """,
                (next_state, event_id, pago_id),
            )
            conn.commit()
            return {"outcome": "updated_non_approved", "estado": next_state, "pago_id": pago_id}

        if currency != str(expected_currency).upper() or amount < float(expected_amount):
            cur.execute(
                """
                UPDATE pagos_intentos
                SET estado = 'INCIERTO', evento_ultimo_id = %s, actualizado_en = NOW()
                WHERE id = %s
                """,
                (event_id, pago_id),
            )
            conn.commit()
            return {"outcome": "amount_or_currency_mismatch", "pago_id": pago_id}

        cur.execute(
            """
            SELECT COUNT(*)
            FROM reservas_stock
            WHERE pedido_id = %s AND estado = 'ACTIVA' AND expira_en > NOW()
            """,
            (pedido_id,),
        )
        active_reservations = int(cur.fetchone()[0])

        if active_reservations == 0:
            refund_key = f"refund:sin_stock:{pago_id}:{external_payment_id}"
            cur.execute(
                """
                INSERT INTO reembolsos (pago_intento_id, pedido_id, idempotency_key, motivo, monto, estado)
                VALUES (%s, %s, %s, 'SIN_STOCK', %s, 'AUTORIZADO')
                ON CONFLICT (idempotency_key) DO NOTHING
                """,
                (pago_id, pedido_id, refund_key, amount),
            )
            cur.execute(
                """
                UPDATE pagos_intentos
                SET estado = 'APROBADO', evento_ultimo_id = %s, actualizado_en = NOW()
                WHERE id = %s
                """,
                (event_id, pago_id),
            )
            conn.commit()
            return {
                "outcome": "late_payment_refund_queued",
                "pago_id": pago_id,
                "pedido_id": pedido_id,
                "refund_key": refund_key,
            }

        cur.execute(
            """
            UPDATE reservas_stock
            SET estado = 'CONFIRMADA', actualizado_en = NOW()
            WHERE pedido_id = %s AND estado = 'ACTIVA'
            """,
            (pedido_id,),
        )
        cur.execute(
            """
            UPDATE pagos_intentos
            SET estado = 'APROBADO', evento_ultimo_id = %s, actualizado_en = NOW()
            WHERE id = %s
            """,
            (event_id, pago_id),
        )

        outbox_payload = json.dumps(
            {
                "pedido_id": pedido_id,
                "pago_id": pago_id,
                "external_reference": external_ref,
                "monto": amount,
                "moneda": currency,
            }
        )
        cur.execute(
            """
            INSERT INTO outbox_eventos (event_id, destino, tipo_evento, payload)
            VALUES
              (%s, 'COMPROBANTES', 'PEDIDO_CONFIRMADO_FISCAL', %s::jsonb),
              (%s, 'NOTIFICACIONES', 'PEDIDO_CONFIRMADO_AVISO', %s::jsonb)
            ON CONFLICT (event_id) DO NOTHING
            """,
            (
                f"fiscal:pedido:{pedido_id}",
                outbox_payload,
                f"notif:pedido:{pedido_id}:confirmado",
                outbox_payload,
            ),
        )

        overpayment = round(amount - float(expected_amount), 2)
        if overpayment > 0:
            cur.execute(
                """
                INSERT INTO reembolsos (pago_intento_id, pedido_id, idempotency_key, motivo, monto, estado)
                VALUES (%s, %s, %s, 'PAGO_EXCEDENTE', %s, 'AUTORIZADO')
                ON CONFLICT (idempotency_key) DO NOTHING
                """,
                (pago_id, pedido_id, f"refund:excedente:{pago_id}", overpayment),
            )

        conn.commit()
        return {
            "outcome": "confirmed",
            "pago_id": pago_id,
            "pedido_id": pedido_id,
            "overpayment_refund": overpayment,
            "cache_keys": [f"pedido:{pedido_id}", "catalogo:stock"],
        }
    except Exception:
        conn.rollback()
        raise
    finally:
        cur.close()


def process_webhook_event(
    event: Dict[str, Any],
    *,
    secret_loader: Callable[[str], Dict[str, Any]] = load_secret,
    payment_fetcher: Callable[[str, str], Dict[str, Any]] = fetch_mercadopago_payment,
    db_connector: Callable[[], Any] = open_db_connection,
    cache_invalidator: Callable[[list[str]], None] = invalidate_redis_keys,
    now_ts: Optional[int] = None,
) -> Dict[str, Any]:
    headers = event.get("headers") or {}
    raw_body = event.get("body") or "{}"
    if event.get("isBase64Encoded"):
        raw_body = base64.b64decode(raw_body).decode("utf-8")

    try:
        payload = json.loads(raw_body) if isinstance(raw_body, str) else dict(raw_body)
    except json.JSONDecodeError:
        return _response(400, {"error": "invalid_json"})

    data_id = str((payload.get("data") or {}).get("id") or (event.get("queryStringParameters") or {}).get("data.id") or "")
    if not data_id:
        return _response(400, {"error": "missing_data_id"})

    webhook_secret = secret_loader(os.environ["WEBHOOK_SECRET_ARN"]).get("signing_secret", "")
    signature_header = _get_header(headers, "x-signature")
    request_id = _get_header(headers, "x-request-id")

    valid, reason = verify_webhook_signature(
        signature_header=signature_header,
        request_id=request_id,
        data_id=data_id,
        signing_secret=webhook_secret,
        now_ts=now_ts,
    )
    if not valid:
        logger.warning("Webhook rechazado por firma: %s", reason)
        return _response(401, {"error": reason})

    payment_secret = secret_loader(os.environ["PAYMENT_SECRET_ARN"])
    access_token = payment_secret.get("access_token") or payment_secret.get("api_key") or ""
    canonical_payment = payment_fetcher(data_id, access_token)

    conn = db_connector()
    try:
        result = reconcile_payment_in_sql(
            conn,
            external_payment_id=data_id,
            event_id=str(payload.get("id") or request_id or data_id),
            canonical_payment=canonical_payment,
        )
    finally:
        conn.close()

    cache_keys = result.pop("cache_keys", [])
    if cache_keys:
        cache_invalidator(cache_keys)

    return _response(200, {"function": FUNCTION_ID, **result})


def handler(event: Dict[str, Any], context: Any) -> Dict[str, Any]:
    return process_webhook_event(event)
