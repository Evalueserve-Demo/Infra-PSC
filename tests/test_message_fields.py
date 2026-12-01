"""The mail's sender and time reach the result: email-processing carries them, mail-preprocessing returns them."""

import importlib.util
import pathlib

import pytest

LAMBDAS = pathlib.Path(__file__).resolve().parent.parent / "lambda"


def load(folder):
    spec = importlib.util.spec_from_file_location(folder.replace("-", "_") + "_fields", LAMBDAS / folder / "lambda_function.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


# What email-processing hands to SQS1: it names the sender and recipient "sender" and "recipient".
CASE = {"case_id": "case-1", "message_id": "m1", "conversation_id": "thread-1", "sender": "vendor@example.com",
        "recipient": "desk@example.com", "subject": "Payment status", "received_at": "2026-11-17T09:00:00+00:00",
        "body": "Where is INV-12345?", "attachments": []}


def test_email_processing_carries_the_time_the_mail_arrived():
    context = load("email-processing").normalized_context(CASE, "case-1")

    assert context["received_at"] == "2026-11-17T09:00:00+00:00"
    assert context["sender"] == "vendor@example.com"


class TestMailPreprocessing:
    @pytest.fixture
    def module(self, monkeypatch):
        module = load("mail-preprocessing")
        allowed = type("Result", (), {"blocked": False, "reason": None})()
        monkeypatch.setattr(module, "screen", lambda *_a: allowed)
        return module

    def test_the_sender_recipient_and_time_come_back_under_the_names_the_workflow_uses(self, module):
        result = module.lambda_handler(CASE, None)

        assert (result["from"], result["to"]) == ("vendor@example.com", "desk@example.com")
        assert result["received_at"] == "2026-11-17T09:00:00+00:00"

    def test_the_classifier_is_told_who_sent_the_mail(self, module):
        assert "vendor@example.com" in module.lambda_handler(CASE, None)["classification_input"]

    def test_the_older_from_and_to_names_still_work(self, module):
        event = {k: v for k, v in CASE.items() if k not in ("sender", "recipient")}
        result = module.lambda_handler({**event, "from": "a@example.com", "to": "b@example.com"}, None)

        assert (result["from"], result["to"]) == ("a@example.com", "b@example.com")
