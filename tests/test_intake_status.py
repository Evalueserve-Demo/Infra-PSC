"""What intake reports for every mail: its status and next step, a failure when an agent cannot answer, and an
extraction that does not ask the model when the text holds no identifier."""

import importlib.util
import io
import json
import pathlib
import sys
import types

import pytest

ROOT = pathlib.Path(__file__).resolve().parent.parent


def load(path, name):
    spec = importlib.util.spec_from_file_location(name, ROOT / path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


@pytest.fixture
def intake():
    from payment_query_platform.intake import invoke_agents
    return invoke_agents


def classified(**kwargs):
    return {"is_payment_related": True, "request_type": "PAYMENT_STATUS_REQUEST", "confidence": 9, **kwargs}


class TestStatusAndNextAction:
    @pytest.mark.parametrize("result, status, action", [
        (classified(), "NEW", "Investigate"),
        (classified(is_payment_related=False, request_type="NOT_PAYMENT_RELATED"), "OUT_OF_SCOPE",
         "No action needed: not a payment request"),
        (classified(request_type="INVOICE_DISPUTE"), "ESCALATED",
         "not a request the investigation can answer (INVOICE_DISPUTE)"),
        (classified(confidence=2), "ESCALATED", "low-confidence classification (2)"),
        (classified(mentions_account_change=True), "ESCALATED", "mentions a change of bank or payment details"),
    ])
    def test_each_kind_of_mail(self, intake, result, status, action):
        assert (intake._status(result), intake._next_action(result)) == (status, action)


class TestAnAgentThatCannotAnswer:
    @pytest.fixture
    def reply(self, intake, monkeypatch):
        monkeypatch.setenv("CLASSIFICATION_RUNTIME_ARN", "arn:runtime")
        monkeypatch.setenv("EXTRACTION_RUNTIME_ARN", "arn:runtime")
        monkeypatch.setattr(intake, "_record_call", lambda *_a: None)

        def answering(payload):
            client = type("Client", (), {"invoke_agent_runtime": lambda self_, **_k: {
                "response": io.BytesIO(json.dumps(payload).encode())}})()
            monkeypatch.setattr(intake.boto3, "client", lambda *_a, **_k: client)
        return answering

    @pytest.mark.parametrize("payload", [{"error": "Provide text, or subject and body."},
                                         {"status": "error", "error": "model refused"}])
    def test_the_failure_is_raised_and_not_read_as_a_mail_to_leave_alone(self, intake, reply, payload):
        reply(payload)

        with pytest.raises(RuntimeError, match="classification agent returned an error"):
            intake.invoke_runtime("classification", {"subject": "s", "body": "b"}, "case-1")

    def test_a_normal_answer_is_returned(self, intake, reply):
        reply({"classification": classified()})

        assert intake.invoke_runtime("classification", {"subject": "s", "body": "b"}, "case-1") == {
            "classification": classified()}


class TestExtractionWithNothingToExtract:
    @pytest.fixture(params=["agents/extraction/main.py", "agents/classification/main.py", "docs/handover/client_app.py"])
    def agent(self, request, monkeypatch):
        pytest.importorskip("bedrock_agentcore")
        # The client's copy imports the starter's model helper, which is not in this repository.
        starter = types.ModuleType("agent")
        starter.model = types.ModuleType("agent.model")
        starter.model.DEFAULT_MODEL_ID, starter.model.load_model = "model", lambda: None
        monkeypatch.setitem(sys.modules, "agent", starter)
        monkeypatch.setitem(sys.modules, "agent.model", starter.model)
        module = load(request.param, "agent_" + request.param.replace("/", "_").replace(".", "_"))
        module.calls = []

        def no_model(*_a, **_k):
            raise AssertionError("the model was called")
        monkeypatch.setattr(module, "_agent", no_model)
        return module

    @pytest.mark.parametrize("body", ["Thanks, Accounts Team | Tel +1 425 555 0100", "ticket 1234 please call", ""])
    def test_the_model_is_not_called_and_the_list_is_empty(self, agent, body):
        answer = agent.extract({"subject": "Hello", "body": body})

        assert answer["extraction"] == {"payment_info": []}

    @pytest.mark.parametrize("body", ["status of INV-55678", "invoice no. 55678", "inv 55678", "PO 4500123456"])
    def test_a_text_with_an_identifier_still_goes_to_the_model(self, agent, body):
        with pytest.raises(AssertionError, match="the model was called"):
            agent.extract({"subject": "Hello", "body": body})
