"""
L04 - enviar-notificaciones
Disparador: SQS q-notificaciones (batch_size=10, ventana 5s, FUERA DE VPC).
Responsabilidad:
  1. Deduplicar entregas usando DynamoDB (PK=event_id, SK=canal_destinatario, TTL=90d).
  2. Enviar notificaciones por SES (email) o SNS (sms / alerta operativa).
  3. Proteger payloads sensibles (OTP): nunca escribir codigos ni PII en logs.
  4. Reportar batchItemFailures para fallos transitorios y omitir duplicados limpiamente.
"""

from __future__ import annotations

import hashlib
import json
import logging
import os
import time
from typing import Any, Dict, List, Optional

FUNCTION_ID = "L04"
FUNCTION_ROLE = "enviar-notificaciones"
DEDUP_TTL_SECONDS = 90 * 24 * 60 * 60

logger = logging.getLogger(FUNCTION_ID)
logger.setLevel(os.getenv("LOG_LEVEL", "INFO"))


def build_channel_recipient_key(channel: str, recipient: str) -> str:
    digest = hashlib.sha256(recipient.strip().lower().encode("utf-8")).hexdigest()[:24]
    return f"{channel.lower()}#{digest}"


def claim_notification_lease(
    dynamodb_client: Any,
    *,
    table_name: str,
    event_id: str,
    canal_destinatario: str,
    now_ts: Optional[int] = None,
) -> bool:
    current = int(time.time()) if now_ts is None else int(now_ts)
    try:
        dynamodb_client.put_item(
            TableName=table_name,
            Item={
                "event_id": {"S": event_id},
                "canal_destinatario": {"S": canal_destinatario},
                "estado": {"S": "EN_PROCESO"},
                "creado_en": {"N": str(current)},
                "ttl": {"N": str(current + DEDUP_TTL_SECONDS)},
            },
            ConditionExpression="attribute_not_exists(event_id) AND attribute_not_exists(canal_destinatario)",
        )
        return True
    except Exception as exc:
        code = getattr(exc, "response", {}).get("Error", {}).get("Code", "")
        if code == "ConditionalCheckFailedException":
            return False
        raise


def mark_notification_sent(
    dynamodb_client: Any, *, table_name: str, event_id: str, canal_destinatario: str
) -> None:
    dynamodb_client.update_item(
        TableName=table_name,
        Key={
            "event_id": {"S": event_id},
            "canal_destinatario": {"S": canal_destinatario},
        },
        UpdateExpression="SET estado = :sent, enviado_en = :ts",
        ExpressionAttributeValues={
            ":sent": {"S": "ENVIADO"},
            ":ts": {"N": str(int(time.time()))},
        },
    )


def release_notification_lease(
    dynamodb_client: Any, *, table_name: str, event_id: str, canal_destinatario: str
) -> None:
    dynamodb_client.delete_item(
        TableName=table_name,
        Key={
            "event_id": {"S": event_id},
            "canal_destinatario": {"S": canal_destinatario},
        },
    )


def dispatch_notification(
    payload: Dict[str, Any], *, ses_client: Any, sns_client: Any
) -> str:
    channel = str(payload.get("channel") or "email").lower()
    recipient = str(payload.get("recipient") or "").strip()
    subject = str(payload.get("subject") or "Notificacion BembaFarma")
    message = str(payload.get("message") or "")

    if channel == "email":
        sender = str(payload.get("sender") or os.getenv("SES_SENDER_EMAIL") or "")
        if not sender or not recipient:
            raise ValueError("email requiere sender y recipient")
        resp = ses_client.send_email(
            Source=sender,
            Destination={"ToAddresses": [recipient]},
            Message={
                "Subject": {"Data": subject, "Charset": "UTF-8"},
                "Body": {"Text": {"Data": message, "Charset": "UTF-8"}},
            },
        )
        return str(resp.get("MessageId") or "ses-ok")

    if channel == "sms":
        if not recipient:
            raise ValueError("sms requiere recipient en formato E.164")
        resp = sns_client.publish(PhoneNumber=recipient, Message=message)
        return str(resp.get("MessageId") or "sns-sms-ok")

    topic_arn = str(payload.get("topic_arn") or os.getenv("SNS_ALERTS_TOPIC_ARN") or "")
    if not topic_arn:
        raise ValueError("alert requiere SNS_ALERTS_TOPIC_ARN")
    resp = sns_client.publish(TopicArn=topic_arn, Subject=subject[:100], Message=message)
    return str(resp.get("MessageId") or "sns-topic-ok")


def process_notification_batch(
    event: Dict[str, Any],
    *,
    dynamodb_client: Any = None,
    ses_client: Any = None,
    sns_client: Any = None,
    now_ts: Optional[int] = None,
) -> Dict[str, Any]:
    records = event.get("Records") or []
    if not records:
        return {"batchItemFailures": []}

    table_name = os.environ["DYNAMODB_TABLE"]
    if dynamodb_client is None or ses_client is None or sns_client is None:
        import boto3

        ddb = dynamodb_client or boto3.client("dynamodb")
        ses = ses_client or boto3.client("ses")
        sns = sns_client or boto3.client("sns")
    else:
        ddb = dynamodb_client
        ses = ses_client
        sns = sns_client

    failures: List[Dict[str, str]] = []
    for record in records:
        message_id = str(record.get("messageId") or "")
        leased = False
        event_id = ""
        canal_destinatario = ""
        try:
            payload = json.loads(record.get("body") or "{}")
            event_id = str(payload.get("event_id") or message_id)
            channel = str(payload.get("channel") or "email").lower()
            recipient = str(payload.get("recipient") or payload.get("topic_arn") or "alerts")
            canal_destinatario = build_channel_recipient_key(channel, recipient)

            leased = claim_notification_lease(
                ddb,
                table_name=table_name,
                event_id=event_id,
                canal_destinatario=canal_destinatario,
                now_ts=now_ts,
            )
            if not leased:
                logger.info("Notificacion duplicada omitida event_id=%s canal=%s", event_id, channel)
                continue

            dispatch_notification(payload, ses_client=ses, sns_client=sns)
            mark_notification_sent(
                ddb,
                table_name=table_name,
                event_id=event_id,
                canal_destinatario=canal_destinatario,
            )
            # Nunca registrar el cuerpo/OTP ni correo/telefono en texto plano
            logger.info("Notificacion enviada event_id=%s canal=%s", event_id, channel)
        except Exception as exc:
            logger.error("Fallo enviando notificacion messageId=%s: %s", message_id, type(exc).__name__)
            if leased and event_id and canal_destinatario:
                try:
                    release_notification_lease(
                        ddb,
                        table_name=table_name,
                        event_id=event_id,
                        canal_destinatario=canal_destinatario,
                    )
                except Exception:
                    pass
            if message_id:
                failures.append({"itemIdentifier": message_id})

    return {"batchItemFailures": failures}


def handler(event: Dict[str, Any], context: Any) -> Dict[str, Any]:
    return process_notification_batch(event or {})
