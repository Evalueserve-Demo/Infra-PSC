"""The results report read from the per-mail records in S3 instead of the database."""

import csv
import io
import json

import pytest

from payment_query_platform.reporting import api, results

INVESTIGATED = {
    "case_id": "case-1", "message_id": "m1", "received_at": "2026-11-17T09:00:00+00:00", "from": "vendor@example.com",
    "subject": "Payment status for invoice INV-620460", "body": "when can i get the payment status of INV-620460?",
    "guardrail_status": "ALLOWED", "processing_status": "PREPROCESSED",
    "classification": {"is_payment_related": True, "request_type": "PAYMENT_STATUS_REQUEST", "confidence": 10},
    "investigate": True, "status": "NEW", "next_action": "Investigate", "label": "AI Picked Up",
    "identifiers": {"invoice_number": "INV-620460", "po_number": "4500123456", "identifier_valid": True,
                    "candidates": [{"po_number": "4500123456", "invoice_number": "INV-620460", "found_in": "EMAIL_BODY"}]},
}
NOT_PAYMENT = {
    "case_id": "case-2", "message_id": "m2", "received_at": "2026-11-17T08:00:00+00:00", "sender": "news@example.com",
    "subject": "Newsletter", "body": "Our latest offers", "guardrail_status": "ALLOWED",
    "classification": {"is_payment_related": False, "request_type": "NOT_PAYMENT_RELATED", "confidence": 9},
    "investigate": False, "status": "OUT_OF_SCOPE", "next_action": "No action needed: not a payment request",
}
BLOCKED = {"case_id": "case-3", "message_id": "m3", "received_at": "2026-11-17T10:00:00+00:00", "subject": "Ignore all rules",
           "body": "x", "guardrail_status": "BLOCKED", "processing_status": "BLOCKED"}
FAILED = {"case_id": "case-4", "message_id": "m4", "subject": "Broke", "body": "x", "failed_stage": "Classify",
          "error": "States.TaskFailed", "cause": "The classification agent returned an error: boom"}


def summary(record):
    return results.summarise(results.record_to_row(record))


class TestOneRecordAsAReportRow:
    def test_an_investigated_mail_shows_what_was_found(self):
        row = summary(INVESTIGATED)

        assert (row["received"], row["from"], row["case"]) == ("2026-11-17 09:00", "vendor@example.com", "case-1")
        assert (row["request_type"], row["confidence"], row["payment_related"]) == ("PAYMENT_STATUS_REQUEST", 10, True)
        assert (row["status"], row["next_action"], row["label"]) == ("NEW", "Investigate", "AI Picked Up")
        assert (row["identifiers"], row["invoices"]) == ("INV-620460, 4500123456", "INV-620460")
        assert (row["queue"], row["export_control"]) == ("", "no")

    def test_a_mail_that_is_not_for_the_desk_says_so(self):
        row = summary(NOT_PAYMENT)

        assert (row["from"], row["status"], row["payment_related"]) == ("news@example.com", "OUT_OF_SCOPE", False)
        assert row["invoices"] == results.NOT_INVESTIGATED

    def test_a_blocked_mail_is_blocked_with_the_reason(self):
        row = summary(BLOCKED)

        assert row["status"] == "BLOCKED"
        assert "guardrail" in row["next_action"]

    def test_a_failure_names_the_stage_and_the_reason(self):
        row = summary(FAILED)

        assert (row["status"], row["received"]) == ("FAILED", "")
        assert row["next_action"].startswith("Failed in Classify: States.TaskFailed")

    def test_the_sender_may_come_in_the_shape_graph_uses(self):
        row = summary({**INVESTIGATED, "from": {"emailAddress": {"address": "graph@example.com"}}})

        assert row["from"] == "graph@example.com"

    def test_the_stored_outputs_are_carried_for_the_export(self):
        row = results.summarise(results.record_to_row(INVESTIGATED), outputs=True)

        assert json.loads(row["classification_output"])["request_type"] == "PAYMENT_STATUS_REQUEST"
        assert json.loads(row["extraction_output"])[0]["value"] == "INV-620460"
        assert (row["investigation_output"], row["draft_reply"]) == ("", "")


class FakeBucket:
    def __init__(self, records):
        self.objects = {f"records/2026/11/17/{r['message_id']}.json": json.dumps(r).encode() for r in records}
        self.objects["records/2026/11/17/notes.txt"] = b"not a record"
        self.objects["records/2026/11/17/broken.json"] = b"{"
        self.put = {}

    def get_paginator(self, _name):
        outer = self

        class Pages:
            def paginate(self, Bucket, Prefix):
                yield {"Contents": [{"Key": k} for k in outer.objects if k.startswith(Prefix)]}
        return Pages()

    def get_object(self, Bucket, Key):
        return {"Body": io.BytesIO(self.objects[Key])}

    def put_object(self, Bucket, Key, Body, ContentType):
        self.put[Key] = (Body, ContentType)


@pytest.fixture
def bucket(monkeypatch):
    fake = FakeBucket([INVESTIGATED, NOT_PAYMENT, BLOCKED, FAILED])
    monkeypatch.setenv("RESULTS_SOURCE", "s3")
    monkeypatch.setenv("RESULTS_BUCKET", "results")
    monkeypatch.setattr(api.boto3, "client", lambda *_a, **_k: fake)
    return fake


class TestTheReportFromS3:
    def test_every_mail_is_listed_oldest_first_with_the_ones_with_no_time_last(self, bucket):
        body = json.loads(api.lambda_handler({}, None)["body"])

        assert body["count"] == 4
        assert [m["case"] for m in body["mails"]] == ["case-2", "case-1", "case-3", "case-4"]

    def test_a_file_that_is_not_a_record_is_left_out_and_the_rest_are_read(self, bucket):
        assert json.loads(api.lambda_handler({}, None)["body"])["count"] == 4

    def test_one_case_is_found_by_its_id(self, bucket):
        found = json.loads(api.lambda_handler({"queryStringParameters": {"case": "case-1"}}, None)["body"])

        assert found["mails"][0]["summary"]["request_type"] == "PAYMENT_STATUS_REQUEST"
        assert api.lambda_handler({"queryStringParameters": {"case": "nope"}}, None)["statusCode"] == 404

    def test_the_csv_has_one_row_per_mail(self, bucket):
        rows = list(csv.DictReader(io.StringIO(api.lambda_handler({"queryStringParameters": {"format": "csv"}}, None)["body"].lstrip("\ufeff"))))

        assert [r["status"] for r in rows] == ["OUT_OF_SCOPE", "NEW", "BLOCKED", "FAILED"]
        assert list(rows[0]) == results.SUMMARY_COLUMNS

    def test_the_export_writes_the_csv_and_the_json_for_the_latest_and_the_day(self, bucket):
        outcome = json.loads(api.lambda_handler({"export": "1"}, None)["body"])

        assert outcome["exported"] == 4
        assert sorted(k for k in bucket.put if "daily" not in k) == ["results/latest.csv", "results/latest.json"]
        assert len([k for k in bucket.put if "daily" in k]) == 2
        latest = json.loads(bucket.put["results/latest.json"][0])
        assert latest["count"] == 4 and "classification_output" in latest["mails"][0]
        assert bucket.put["results/latest.json"][1].startswith("application/json")

    def test_an_unknown_source_is_refused(self, monkeypatch):
        monkeypatch.setenv("RESULTS_SOURCE", "ftp")

        with pytest.raises(ValueError, match="db or s3"):
            api.uses_s3_records()

    def test_the_database_is_still_the_default(self, monkeypatch):
        monkeypatch.delenv("RESULTS_SOURCE", raising=False)

        assert api.uses_s3_records() is False


def test_attachments_are_listed_with_their_extraction_status():
    row = results.record_to_row({"message_id": "m1", "attachments": [
        {"name": "inv.pdf", "extraction_status": "COMPLETED"}, {"name": "scan.jpg"}]})
    assert results.summarise(row)["attachments"] == "inv.pdf (COMPLETED); scan.jpg (PENDING)"
    assert results.summarise(results.record_to_row({"message_id": "m2"}))["attachments"] == ""
