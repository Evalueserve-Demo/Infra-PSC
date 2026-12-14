"""The S/4HANA and SPVR tools in LIVE mode: settings in, one HTTP call out, the answer in the tool's shape."""

import io
import json
import urllib.error
import urllib.request

import pytest

import s4hana_tool as s4
import spvr_tool as spvr

API1 = {"invoiceStatus": "Reconciled", "vendor": "001235", "companyCode": "1000", "purchaseOrganisation": "2000"}
API2 = {"paymentStatus": "Scheduled", "currentPaymentTerms": "01/15/2099", "currentDueDate": "01/15/2099"}
API3 = {"block": True, "waitingOnW8W9Block": True}


class Reply:
    def __init__(self, body):
        self.body = json.dumps(body).encode()

    def read(self):
        return self.body

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False


class Api:
    """Stands in for the network: answers by a piece of the address, and remembers what was asked."""

    def __init__(self, monkeypatch, answers):
        self.answers, self.requests = answers, []
        monkeypatch.setattr(urllib.request, "urlopen", self.urlopen)

    def urlopen(self, request, timeout=None):
        self.requests.append(request)
        for part, answer in self.answers.items():
            if part in request.full_url:
                if isinstance(answer, Exception):
                    raise answer
                if isinstance(answer, tuple):  # (status, body): a failed request
                    status, body = answer
                    raise urllib.error.HTTPError(request.full_url, status, "failed", {}, io.BytesIO(json.dumps(body).encode()))
                return Reply(answer)
        raise AssertionError(f"unexpected call to {request.full_url}")


@pytest.fixture(autouse=True)
def live(monkeypatch):
    for name in ("API_BASE_URL", "API1_PATH", "API1_METHOD", "API2_PATH", "API3_PATH", "API_PARAM_MAP",
                 "API_RESPONSE_KEY", "API_AUTH", "API_SECRET_ARN"):
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setenv("S4HANA_INTEGRATION_MODE", "LIVE")
    monkeypatch.setenv("SPVR_INTEGRATION_MODE", "LIVE")
    monkeypatch.setenv("API_BASE_URL", "https://gateway.example/s4/")
    monkeypatch.setenv("API1_PATH", "/invoice")
    monkeypatch.setenv("API2_PATH", "payment")
    monkeypatch.setenv("API3_PATH", "/supplier")
    for module in (s4, spvr):
        module._token.update(value=None, expires=0.0)
        module._secrets.clear()


def test_a_get_sends_the_arguments_in_the_query_and_reads_the_answer(monkeypatch):
    api = Api(monkeypatch, {"/invoice": API1})
    result = s4.s4_get_invoice_reconciliation("4500123456", "INV-10234")
    assert api.requests[0].full_url == "https://gateway.example/s4/invoice?po_id=4500123456&supplier_invoice_id=INV-10234"
    assert api.requests[0].get_method() == "GET"
    assert (result["found"], result["reconciled"], result["vendor"], result["source"]) == (True, True, "001235", "s4hana")


def test_the_argument_names_can_be_renamed_for_the_api(monkeypatch):
    monkeypatch.setenv("API_PARAM_MAP", '{"po_id": "PurchaseOrder", "supplier_invoice_id": "SupplierInvoice"}')
    api = Api(monkeypatch, {"/invoice": API1})
    s4.s4_get_invoice_reconciliation("4500123456", "INV-10234")
    assert "PurchaseOrder=4500123456&SupplierInvoice=INV-10234" in api.requests[0].full_url


def test_a_post_sends_a_json_body(monkeypatch):
    monkeypatch.setenv("API1_METHOD", "post")
    api = Api(monkeypatch, {"/invoice": API1})
    s4.s4_get_invoice_reconciliation("4500123456", "INV-10234")
    request = api.requests[0]
    assert request.get_method() == "POST"
    assert json.loads(request.data) == {"po_id": "4500123456", "supplier_invoice_id": "INV-10234"}
    assert request.get_header("Content-type") == "application/json"


def test_the_answer_can_be_wrapped_in_a_key(monkeypatch):
    monkeypatch.setenv("API_RESPONSE_KEY", "d")
    Api(monkeypatch, {"/invoice": {"d": API1}})
    assert s4.s4_get_invoice_reconciliation("4500123456", "INV-10234")["vendor"] == "001235"


def test_an_api_key_goes_in_the_header_the_secret_names(monkeypatch):
    monkeypatch.setenv("API_AUTH", "API_KEY")
    monkeypatch.setattr(s4, "_secret", lambda: {"api_key": "k-1", "header": "apikey"})
    api = Api(monkeypatch, {"/invoice": API1})
    s4.s4_get_invoice_reconciliation("4500123456", "INV-10234")
    assert api.requests[0].get_header("Apikey") == "k-1"


def test_an_oauth_token_is_fetched_once_and_reused(monkeypatch):
    monkeypatch.setenv("API_AUTH", "OAUTH")
    monkeypatch.setattr(s4, "_secret", lambda: {"token_url": "https://idp.example/token", "client_id": "id",
                                                 "client_secret": "secret", "scope": "read"})
    api = Api(monkeypatch, {"idp.example": {"access_token": "t-1", "expires_in": 3600}, "/invoice": API1})
    s4.s4_get_invoice_reconciliation("4500123456", "INV-10234")
    s4.s4_get_invoice_reconciliation("4500123456", "INV-10234")
    token_calls = [r for r in api.requests if "idp.example" in r.full_url]
    api_calls = [r for r in api.requests if "/invoice" in r.full_url]
    assert len(token_calls) == 1
    assert b"grant_type=client_credentials" in token_calls[0].data and b"scope=read" in token_calls[0].data
    assert all(r.get_header("Authorization") == "Bearer t-1" for r in api_calls)


def test_a_bad_auth_setting_is_reported_not_raised(monkeypatch):
    monkeypatch.setenv("API_AUTH", "KERBEROS")
    Api(monkeypatch, {})
    assert "AuthFailed" in s4.s4_get_invoice_reconciliation("4500123456", "INV-10234")["error"]


def test_no_such_invoice_is_an_answer(monkeypatch):
    Api(monkeypatch, {"/invoice": (404, {"message": "not found"})})
    result = s4.s4_get_invoice_reconciliation("4500123456", "INV-1")
    assert (result["found"], result["present_in_s4"], result["source"]) == (False, False, "s4hana")


def test_a_rejected_request_is_a_failure_not_a_missing_invoice(monkeypatch):
    Api(monkeypatch, {"/payment": (400, {"code": "INVALID_REQUEST", "message": "Invoice format is not valid"})})
    result = s4.s4_get_payment_status("4500123456", "bad")
    assert "found" not in result
    assert "INVALID_REQUEST" in result["error"] and "S/4HANA could not answer" in result["error"]


def test_an_api_that_cannot_be_reached_is_a_failure(monkeypatch):
    Api(monkeypatch, {"/invoice": urllib.error.URLError("timed out")})
    assert "Unreachable" in s4.s4_get_invoice_reconciliation("4500123456", "INV-1")["error"]


def test_a_missing_setting_says_which(monkeypatch):
    monkeypatch.delenv("API1_PATH")
    Api(monkeypatch, {})
    result = s4.s4_get_invoice_reconciliation("4500123456", "INV-1")
    assert "NotConfigured" in result["error"] and "API1_PATH" in result["error"]


def test_payment_status_is_read_from_the_real_answer(monkeypatch):
    Api(monkeypatch, {"/payment": API2})
    result = s4.s4_get_payment_status("4500123456", "INV-10234")
    assert (result["payment_status"], result["due_date_passed"], result["source"]) == ("Scheduled", False, "s4hana")


def test_the_supplier_check_calls_spvr_with_the_best_code(monkeypatch):
    api = Api(monkeypatch, {"/supplier": API3})
    result = spvr.spvr_get_supplier_block("001234", "1000", "2000")
    assert "best_code=BE1234&company_code=1000&purchase_organisation=2000" in api.requests[0].full_url
    assert (result["in_spvr"], result["blocked"], result["active_blocks"], result["source"]) == (
        True, True, ["waitingOnW8W9Block"], "spvr")


def test_a_supplier_that_is_not_registered_is_an_answer(monkeypatch):
    Api(monkeypatch, {"/supplier": (404, {})})
    assert spvr.spvr_get_supplier_block("001234", "1000", "2000")["in_spvr"] is False


def test_a_spvr_failure_is_reported_as_one(monkeypatch):
    Api(monkeypatch, {"/supplier": (500, {"message": "down"})})
    assert "SPVR could not answer" in spvr.spvr_get_supplier_block("001234", "1000", "2000")["error"]


def test_without_the_live_setting_the_tools_use_their_mock_data(monkeypatch):
    monkeypatch.delenv("S4HANA_INTEGRATION_MODE")
    monkeypatch.delenv("SPVR_INTEGRATION_MODE")
    Api(monkeypatch, {})  # any network call would fail the test
    assert s4.s4_get_invoice_reconciliation("4500123456", "INV-10234")["source"] == "mock"
    assert spvr.spvr_get_supplier_block("001234", "1000", "2000")["source"] == "mock"


def test_every_pair_in_the_secret_is_sent_as_a_header(monkeypatch):
    monkeypatch.setenv("API_AUTH", "HEADERS")
    monkeypatch.setattr(s4, "_secret", lambda: {"X-Client-Id": "id-1", "X-Client-Secret": "secret-1"})
    api = Api(monkeypatch, {"/invoice": API1})
    s4.s4_get_invoice_reconciliation("4500123456", "INV-10234")
    assert api.requests[0].get_header("X-client-id") == "id-1"
    assert api.requests[0].get_header("X-client-secret") == "secret-1"


def test_the_real_s4hana_setup_posts_the_names_the_api_expects(monkeypatch):
    monkeypatch.setenv("API1_METHOD", "POST")
    monkeypatch.setenv("API_PARAM_MAP", '{"po_id": "poId", "supplier_invoice_id": "supplierInvoiceId"}')
    api = Api(monkeypatch, {"/invoice": API1})
    s4.s4_get_invoice_reconciliation("7000014447", "4447")
    assert json.loads(api.requests[0].data) == {"poId": "7000014447", "supplierInvoiceId": "4447"}
