"""Pruebas unitarias offline para las 8 Lambdas V6 (iac/lambdas/l01..l08)."""

from __future__ import annotations

import hashlib
import hmac
import importlib.util
import json
import os
import unittest
from pathlib import Path
from typing import Any, Dict, List, Tuple

IAC_ROOT = Path(__file__).resolve().parents[1]


def load_lambda_module(lambda_id: str):
    path = IAC_ROOT / "lambdas" / lambda_id / "index.py"
    spec = importlib.util.spec_from_file_location(f"lambda_{lambda_id}", path)
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class FakeCursor:
    def __init__(self, responses: List[Tuple[str, Any]]):
        self.responses = list(responses)
        self.executed: List[Tuple[str, Any]] = []
        self.closed = False

    def execute(self, sql: str, params: Any = None):
        self.executed.append((sql.strip(), params))

    def fetchone(self):
        kind, val = self.responses.pop(0)
        assert kind == "one", f"Expected fetchone, got {kind}"
        return val

    def fetchall(self):
        kind, val = self.responses.pop(0)
        assert kind == "all", f"Expected fetchall, got {kind}"
        return val

    def close(self):
        self.closed = True


class FakeConn:
    def __init__(self, responses: List[Tuple[str, Any]]):
        self.cur = FakeCursor(responses)
        self.committed = 0
        self.rolled_back = 0
        self.closed = False

    def cursor(self):
        return self.cur

    def commit(self):
        self.committed += 1

    def rollback(self):
        self.rolled_back += 1

    def close(self):
        self.closed = True


class FakeS3:
    def __init__(self):
        self.puts: List[Dict[str, Any]] = []

    def put_object(self, **kwargs):
        self.puts.append(kwargs)


class FakeDynamoError(Exception):
    def __init__(self, code: str):
        super().__init__(code)
        self.response = {"Error": {"Code": code}}


class FakeDynamo:
    def __init__(self):
        self.items: Dict[Tuple[str, str], Dict[str, Any]] = {}

    def put_item(self, TableName: str, Item: Dict[str, Any], ConditionExpression: str = ""):
        key = (Item["event_id"]["S"], Item["canal_destinatario"]["S"])
        if key in self.items:
            raise FakeDynamoError("ConditionalCheckFailedException")
        self.items[key] = Item

    def update_item(self, TableName: str, Key: Dict[str, Any], **kwargs):
        key = (Key["event_id"]["S"], Key["canal_destinatario"]["S"])
        self.items[key]["estado"] = {"S": "ENVIADO"}

    def delete_item(self, TableName: str, Key: Dict[str, Any]):
        key = (Key["event_id"]["S"], Key["canal_destinatario"]["S"])
        self.items.pop(key, None)


class FakeSES:
    def __init__(self, fail: bool = False):
        self.fail = fail
        self.sent: List[Dict[str, Any]] = []

    def send_email(self, **kwargs):
        if self.fail:
            raise RuntimeError("SES transient error")
        self.sent.append(kwargs)
        return {"MessageId": "ses-msg-1"}


class FakeSNS:
    def __init__(self):
        self.published: List[Dict[str, Any]] = []

    def publish(self, **kwargs):
        self.published.append(kwargs)
        return {"MessageId": "sns-msg-1"}


class FakeSQS:
    def __init__(self, fail_ids: set[str] | None = None):
        self.fail_ids = fail_ids or set()
        self.batches: List[Tuple[str, List[Dict[str, Any]]]] = []

    def send_message_batch(self, QueueUrl: str, Entries: List[Dict[str, Any]]):
        self.batches.append((QueueUrl, Entries))
        ok, bad = [], []
        for entry in Entries:
            if entry["Id"] in self.fail_ids:
                bad.append({"Id": entry["Id"], "Code": "InternalError"})
            else:
                ok.append({"Id": entry["Id"], "MessageId": f"sqs-{entry['Id']}"})
        return {"Successful": ok, "Failed": bad}


class TestLambdasV6(unittest.TestCase):
    def setUp(self):
        self._orig_env = os.environ.copy()
        os.environ.update(
            {
                "DOCS_BUCKET": "bembafarma-dev-docs-123456789012",
                "WEBHOOK_SECRET_ARN": "arn:aws:secretsmanager:us-east-1:123456789012:secret:webhook",
                "PAYMENT_SECRET_ARN": "arn:aws:secretsmanager:us-east-1:123456789012:secret:payment",
                "NUBEFACT_SECRET_ARN": "arn:aws:secretsmanager:us-east-1:123456789012:secret:nubefact",
                "DYNAMODB_TABLE": "bembafarma-dev-notificacion-idempotencia",
                "SNS_ALERTS_TOPIC_ARN": "arn:aws:sns:us-east-1:123456789012:alerts",
                "SES_SENDER_EMAIL": "no-reply@bembafarma.pe",
                "SQS_COMPROBANTES_URL": "https://sqs.us-east-1.amazonaws.com/123/q-comprobantes",
                "SQS_NOTIFICACIONES_URL": "https://sqs.us-east-1.amazonaws.com/123/q-notificaciones",
                "OUTBOX_BATCH_SIZE": "10",
            }
        )

    def tearDown(self):
        os.environ.clear()
        os.environ.update(self._orig_env)

    def test_l01_rejects_invalid_signature_and_confirms_valid_payment(self):
        l01 = load_lambda_module("l01")
        now_ts = 1765000000
        secret = "super-webhook-secret"
        req_id = "req-123"
        data_id = "mp-999"

        secrets = lambda arn: {"signing_secret": secret, "access_token": "mp-tok"}

        bad_resp = l01.process_webhook_event(
            {
                "headers": {"x-signature": f"ts={now_ts},v1=deadbeef", "x-request-id": req_id},
                "body": json.dumps({"id": "evt-1", "data": {"id": data_id}}),
            },
            secret_loader=secrets,
            now_ts=now_ts,
        )
        self.assertEqual(bad_resp["statusCode"], 401)

        manifest = f"id:{data_id};request-id:{req_id};ts:{now_ts};"
        v1 = hmac.new(secret.encode(), manifest.encode(), hashlib.sha256).hexdigest()

        conn = FakeConn(
            [
                ("one", (10, 55, 100.0, "PEN", "PENDIENTE")),
                ("one", (1,)),
            ]
        )
        invalidated: List[str] = []
        ok_resp = l01.process_webhook_event(
            {
                "headers": {"x-signature": f"ts={now_ts},v1={v1}", "x-request-id": req_id},
                "body": json.dumps({"id": "evt-2", "data": {"id": data_id}}),
            },
            secret_loader=secrets,
            payment_fetcher=lambda pid, tok: {
                "status": "approved",
                "transaction_amount": 100.0,
                "currency_id": "PEN",
                "external_reference": "PED-55",
            },
            db_connector=lambda: conn,
            cache_invalidator=lambda keys: invalidated.extend(keys),
            now_ts=now_ts,
        )
        self.assertEqual(ok_resp["statusCode"], 200)
        body = json.loads(ok_resp["body"])
        self.assertEqual(body["outcome"], "confirmed")
        self.assertEqual(conn.committed, 1)
        self.assertTrue(conn.closed)
        self.assertIn("pedido:55", invalidated)

    def test_l01_queues_durable_refund_when_stock_reservation_expired(self):
        l01 = load_lambda_module("l01")
        conn = FakeConn(
            [
                ("one", (11, 56, 80.0, "PEN", "PENDIENTE")),
                ("one", (0,)),
            ]
        )
        res = l01.reconcile_payment_in_sql(
            conn,
            external_payment_id="mp-late",
            event_id="evt-late",
            canonical_payment={"status": "approved", "transaction_amount": 80.0, "currency_id": "PEN"},
        )
        self.assertEqual(res["outcome"], "late_payment_refund_queued")
        self.assertTrue(any("INSERT INTO reembolsos" in sql for sql, _ in conn.cur.executed))

    def test_l02_generates_csv_and_json_reports_with_kms(self):
        l02 = load_lambda_module("l02")
        conn = FakeConn([("all", [(1, 14, 2450.50), (2, 7, 980.00)])])
        s3 = FakeS3()

        res = l02.generate_and_store_reports({"date": "2026-12-10"}, db_connector=lambda: conn, s3_client=s3)
        self.assertEqual(res["rows"], 2)
        self.assertEqual(len(s3.puts), 2)
        self.assertEqual(s3.puts[0]["Key"], "reportes/2026/12/10/resumen-2026-12-10.csv")
        self.assertEqual(s3.puts[0]["ServerSideEncryption"], "aws:kms")
        self.assertTrue(conn.closed)

    def test_l03_emits_document_saves_s3_and_skips_duplicates(self):
        l03 = load_lambda_module("l03")
        s3 = FakeS3()

        conn_new = FakeConn([("one", (99, "PENDIENTE", None, None, None))])
        res = l03.process_sqs_batch(
            {
                "Records": [
                    {
                        "messageId": "m-1",
                        "body": json.dumps({"pedido_id": 77, "tipo": "BOLETA"}),
                    }
                ]
            },
            db_connector=lambda: conn_new,
            secret_loader=lambda arn: {"token": "nf-tok"},
            s3_client=s3,
            emitter=lambda payload, tok, url: {
                "serie": "B001",
                "numero": "000123",
                "aceptada_por_sunat": True,
                "enlace_del_pdf": "https://nf/b.pdf",
                "enlace_del_xml": "https://nf/b.xml",
            },
            downloader=lambda url: b"file-bytes",
        )
        self.assertEqual(res, {"batchItemFailures": []})
        self.assertEqual([p["Key"] for p in s3.puts], ["comprobantes/B001-000123.pdf", "comprobantes/B001-000123.xml"])

        # Duplicado ya aceptado no debe llamar a Nubefact
        called = False
        def fail_if_called(*args, **kwargs):
            nonlocal called
            called = True
            raise AssertionError("No debe reemitir documento aceptado")

        conn_dup = FakeConn([("one", (99, "ACEPTADO", "B001", "000123", "comprobantes/B001-000123.pdf"))])
        dup_out = l03.emit_single_document(
            {"pedido_id": 77, "tipo": "BOLETA"},
            conn=conn_dup,
            s3_client=s3,
            nubefact_token="nf-tok",
            nubefact_url="https://nf",
            emitter=fail_if_called,
        )
        self.assertEqual(dup_out["outcome"], "already_emitted")
        self.assertFalse(called)

    def test_l04_deduplicates_with_dynamodb_and_reports_transient_failures(self):
        l04 = load_lambda_module("l04")
        ddb = FakeDynamo()
        ses = FakeSES()
        sns = FakeSNS()

        event = {
            "Records": [
                {
                    "messageId": "msg-1",
                    "body": json.dumps(
                        {
                            "event_id": "evt-otp-1",
                            "channel": "email",
                            "recipient": "cliente@example.com",
                            "subject": "Codigo OTP",
                            "message": "Tu codigo es 123456",
                        }
                    ),
                },
                {
                    "messageId": "msg-2",
                    "body": json.dumps(
                        {
                            "event_id": "evt-otp-1",
                            "channel": "email",
                            "recipient": "cliente@example.com",
                            "subject": "Codigo OTP",
                            "message": "Tu codigo es 123456",
                        }
                    ),
                },
            ]
        }

        res = l04.process_notification_batch(event, dynamodb_client=ddb, ses_client=ses, sns_client=sns, now_ts=1765000000)
        self.assertEqual(res, {"batchItemFailures": []})
        self.assertEqual(len(ses.sent), 1)  # segundo mensaje omitido por DynamoDB

        # Error transitorio libera lease y reporta batchItemFailures
        ses_fail = FakeSES(fail=True)
        res_fail = l04.process_notification_batch(
            {
                "Records": [
                    {
                        "messageId": "msg-3",
                        "body": json.dumps(
                            {
                                "event_id": "evt-fail-1",
                                "channel": "email",
                                "recipient": "otro@example.com",
                                "message": "Hola",
                            }
                        ),
                    }
                ]
            },
            dynamodb_client=ddb,
            ses_client=ses_fail,
            sns_client=sns,
            now_ts=1765000000,
        )
        self.assertEqual(res_fail, {"batchItemFailures": [{"itemIdentifier": "msg-3"}]})
        self.assertEqual(len(ddb.items), 1)  # lease fallido liberado

    def test_l05_releases_expired_reservations_and_delegates_uncertain_payments(self):
        l05 = load_lambda_module("l05")
        conn = FakeConn(
            [
                ("all", [(1, 101, 501, 2), (2, 102, 502, 4)]),
                ("one", (0,)),  # pedido 101 sin pagos pendientes -> liberar
                ("one", (1,)),  # pedido 102 con pago pendiente -> delegar a L07
            ]
        )
        invalidated: List[str] = []
        res = l05.run_job({}, db_connector=lambda: conn, cache_invalidator=lambda keys: invalidated.extend(keys))
        self.assertEqual(res["released"], 1)
        self.assertEqual(res["delegated_to_l07"], 1)
        self.assertEqual(invalidated, ["producto:501:stock"])
        self.assertTrue(conn.closed)

    def test_l06_publishes_outbox_to_matching_queues_and_handles_partial_failure(self):
        l06 = load_lambda_module("l06")
        conn = FakeConn(
            [
                (
                    "all",
                    [
                        (1, "evt-1", "COMPROBANTES", "PEDIDO_CONFIRMADO_FISCAL", {"pedido_id": 10}, 0),
                        (2, "evt-2", "NOTIFICACIONES", "PEDIDO_CONFIRMADO_AVISO", {"pedido_id": 10}, 0),
                    ],
                )
            ]
        )
        sqs = FakeSQS(fail_ids={"2"})
        res = l06.publish_outbox({}, db_connector=lambda: conn, sqs_client=sqs)
        self.assertEqual(res["published"], 1)
        self.assertEqual(res["failed"], 1)
        self.assertEqual(len(sqs.batches), 2)
        self.assertTrue(conn.closed)

    def test_l07_reconciles_payments_and_enforces_refundable_balance(self):
        l07 = load_lambda_module("l07")
        conn = FakeConn(
            [
                ("all", [(10, 500, "mp-10", 100.0, "INCIERTO")]),
                (
                    "all",
                    [
                        (20, 10, 500, "ref-ok", 40.0, "mp-10", 100.0),
                        (21, 10, 500, "ref-over", 70.0, "mp-10", 100.0),
                    ],
                ),
                ("one", (0.0,)),   # ref-ok: 0 + 40 <= 100 -> ejecuta
                ("one", (40.0,)),  # ref-over: 40 + 70 > 100 -> rechaza
            ]
        )
        refunds_called: List[Tuple[str, float, str]] = []
        res = l07.reconcile_payments_and_refunds(
            {},
            db_connector=lambda: conn,
            secret_loader=lambda arn: {"access_token": "mp-tok"},
            payment_fetcher=lambda pid, tok: {"status": "approved"},
            refund_executor=lambda pid, amt, key, tok: (refunds_called.append((pid, amt, key)) or {"id": "mp-ref-1"}),
            cache_invalidator=lambda keys: None,
        )
        self.assertEqual(res["reconciled_payments"], 1)
        self.assertEqual(res["completed_refunds"], 1)
        self.assertEqual(res["rejected_refunds"], 1)
        self.assertEqual(refunds_called, [("mp-10", 40.0, "ref-ok")])
        self.assertTrue(conn.closed)

    def test_l08_recovers_missing_files_without_reemitting_and_alerts_stale_docs(self):
        l08 = load_lambda_module("l08")
        conn = FakeConn(
            [
                (
                    "all",
                    [
                        (1, "GRE", "GRE:pedido:10", "T001", "0001", "INCIERTO", None, None, None, 22.5),
                    ],
                )
            ]
        )
        s3 = FakeS3()
        res = l08.reconcile_fiscal_documents(
            {},
            db_connector=lambda: conn,
            secret_loader=lambda arn: {"token": "nf-tok"},
            s3_client=s3,
            status_querier=lambda identidad, tipo, s, n, tok, url: {
                "serie": "T001",
                "numero": "0001",
                "aceptada_por_sunat": False,
                "enlace_del_pdf": "https://nf/gre.pdf",
            },
            downloader=lambda url: b"pdf-content",
        )
        self.assertEqual(res["reconciled"], 1)
        self.assertEqual(res["recovered_files"], 1)
        self.assertEqual(res["stale_alerts"], ["GRE:pedido:10"])
        self.assertEqual(s3.puts[0]["Key"], "guias/T001-0001.pdf")
        self.assertTrue(conn.closed)


if __name__ == "__main__":
    unittest.main()
