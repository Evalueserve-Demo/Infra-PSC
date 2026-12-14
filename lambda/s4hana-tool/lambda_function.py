"""PSC #390 SAP S/4HANA Tool Lambda. The shared tool helpers and the handler, in one file."""

# ===== Shared tool helpers =====
"""Shared plumbing for the tool Lambdas.

Every tool container serves several operations from one function. The Gateway
names the operation in the client context as "<target>___<tool>", which
resolve_tool_name unpacks, and dispatch routes.

call_api is here because the API-backed tools all talk to an enterprise system
the same way: a GET or POST over HTTPS, a short timeout, and a readable error
rather than a stack trace. When a system becomes real this is where its
credentials and network path will go.
"""

import json
import urllib.error
import urllib.parse
import urllib.request

TIMEOUT_SECONDS = 20
MAX_ARG_BYTES = 8000


def resolve_tool_name(context) -> str:
    client_context = getattr(context, "client_context", None)
    custom = getattr(client_context, "custom", None) if client_context else None
    raw = (custom or {}).get("bedrockAgentCoreToolName", "") if custom else ""
    return raw.split("___", 1)[1] if "___" in raw else raw


def call_api(url: str, method: str = "GET", body: dict | None = None) -> dict:
    """Call an enterprise system and return its JSON, or a readable error.

    A 404 is an answer, not a failure: "no payment block exists" is exactly
    what the agent needs to know, so the body is returned rather than raised.
    """
    data = json.dumps(body).encode() if body is not None else None
    headers = {"Content-Type": "application/json"} if data else {}
    request = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(request, timeout=TIMEOUT_SECONDS) as response:
            return json.loads(response.read().decode("utf-8"))
    except urllib.error.HTTPError as exc:
        try:
            return json.loads(exc.read().decode("utf-8"))
        except Exception:
            return {"error": {"code": str(exc.code), "message": exc.reason}}
    except urllib.error.URLError as exc:
        return {"error": {"code": "Unreachable", "message": f"{url} could not be reached: {exc.reason}"}}
    except json.JSONDecodeError:
        return {"error": {"code": "BadResponse", "message": f"{url} did not return JSON."}}


def dispatch(table: dict, event, context):
    """Route one Gateway tool call to the function that serves it."""
    name = resolve_tool_name(context)
    entry = table.get(name)
    if entry is None:
        return {"error": f"Unknown tool: {name!r}"}
    if not isinstance(event, dict):
        return {"error": "Expected a JSON object of tool arguments."}
    if len(str(event)) > MAX_ARG_BYTES:
        return {"error": "Arguments exceed the size limit."}

    func, required = entry
    for field in required:
        value = event.get(field)
        if not isinstance(value, str) or not value.strip():
            return {"error": f"{field} must be a non-empty string."}
    return func(**{k: v for k, v in event.items() if k != "tool"})


# ===== Live API access =====
"""Calling the real enterprise API, when the tool runs in LIVE mode.

Everything that differs between environments is a setting, so moving to another environment is a
change of values, not of code. Settings come from the Lambda's environment:

    API_BASE_URL          the API gateway's base address
    API1_PATH, API2_PATH  the paths of the S/4HANA calls (API3_PATH for SPVR); API<n>_METHOD is GET or POST
    API_PARAM_MAP         optional JSON that renames the tool's argument names to the API's, for example
                          {"po_id": "PurchaseOrder", "supplier_invoice_id": "SupplierInvoice"}
    API_RESPONSE_KEY      optional: the key the API wraps its answer in, for example "d" or "data"
    API_DATE_FORMAT       the date format the API returns, defaults to %m/%d/%Y
    API_AUTH              NONE (the default), API_KEY, HEADERS or OAUTH
    API_SECRET_ARN        the Secrets Manager secret holding the credentials, as JSON:
                              API_KEY  {"api_key": "...", "header": "x-api-key"}
                              HEADERS  {"<header name>": "<value>", ...}   every pair is sent as a header,
                                       for example X-IBM-Client-Id and X-IBM-Client-Secret
                              OAUTH    {"token_url": "...", "client_id": "...", "client_secret": "...",
                                        "scope": "..."}   (scope is optional)

A call that fails comes back as {"error": {"code": ..., "message": ...}}. A 404 has the code NotFound,
which is an answer ("no such invoice"); any other code means the system could not answer.
"""

import base64
import os
import time

DATE_FORMAT = os.getenv("API_DATE_FORMAT", "%m/%d/%Y")

_secrets = {}
_token = {"value": None, "expires": 0.0}


def _secret() -> dict:
    arn = os.getenv("API_SECRET_ARN")
    if not arn:
        return {}
    if arn not in _secrets:
        import boto3
        _secrets[arn] = json.loads(boto3.client("secretsmanager").get_secret_value(SecretId=arn)["SecretString"])
    return _secrets[arn]


def _oauth_token(secret: dict) -> str:
    """A bearer token by the client-credentials grant, kept until it is about to expire."""
    if _token["value"] and time.time() < _token["expires"]:
        return _token["value"]
    form = {"grant_type": "client_credentials"}
    if secret.get("scope"):
        form["scope"] = secret["scope"]
    basic = base64.b64encode(f"{secret['client_id']}:{secret['client_secret']}".encode()).decode()
    request = urllib.request.Request(
        secret["token_url"], data=urllib.parse.urlencode(form).encode(), method="POST",
        headers={"Authorization": f"Basic {basic}", "Content-Type": "application/x-www-form-urlencoded"})
    with urllib.request.urlopen(request, timeout=TIMEOUT_SECONDS) as response:
        body = json.loads(response.read().decode("utf-8"))
    _token.update(value=body["access_token"], expires=time.time() + int(body.get("expires_in", 300)) - 30)
    return _token["value"]


def _auth_headers() -> dict:
    mode = os.getenv("API_AUTH", "NONE").strip().upper()
    if mode == "NONE":
        return {}
    secret = _secret()
    if mode == "API_KEY":
        return {secret.get("header", "x-api-key"): secret["api_key"]}
    if mode == "HEADERS":
        return {str(name): str(value) for name, value in secret.items()}
    if mode == "OAUTH":
        return {"Authorization": f"Bearer {_oauth_token(secret)}"}
    raise ValueError(f"API_AUTH must be NONE, API_KEY, HEADERS or OAUTH, not {mode!r}")


def _error(code: str, message: str) -> dict:
    return {"error": {"code": code, "message": message}}


def _http_error(exc: urllib.error.HTTPError) -> dict:
    """What the API said about a failed request: its own code and message when it gave them."""
    try:
        body = json.loads(exc.read().decode("utf-8"))
    except Exception:
        body = {}
    detail = body.get("error") if isinstance(body.get("error"), dict) else body
    code = "NotFound" if exc.code == 404 else str(detail.get("code") or exc.code)
    return _error(code, str(detail.get("message") or exc.reason)[:300])


def live_call(path_setting: str, args: dict) -> dict:
    """One call to the real API: the settings name the path, the arguments go as a query or a body."""
    base, path = os.getenv("API_BASE_URL", "").rstrip("/"), os.getenv(path_setting, "")
    if not base or not path:
        return _error("NotConfigured", f"API_BASE_URL and {path_setting} must be set for LIVE mode.")
    method = os.getenv(path_setting.replace("_PATH", "_METHOD"), "GET").strip().upper()
    names = json.loads(os.getenv("API_PARAM_MAP") or "{}")
    params = {names.get(key, key): value for key, value in args.items()}
    url, body = f"{base}/{path.lstrip('/')}", None
    if method == "GET":
        url += "?" + urllib.parse.urlencode(params)
    else:
        body = json.dumps(params).encode()
    try:
        headers = {"Accept": "application/json", **({"Content-Type": "application/json"} if body else {}),
                   **_auth_headers()}
    except Exception as exc:
        return _error("AuthFailed", f"{type(exc).__name__}: {exc}")
    try:
        request = urllib.request.Request(url, data=body, headers=headers, method=method)
        with urllib.request.urlopen(request, timeout=TIMEOUT_SECONDS) as response:
            answer = json.loads(response.read().decode("utf-8"))
    except urllib.error.HTTPError as exc:
        return _http_error(exc)
    except urllib.error.URLError as exc:
        return _error("Unreachable", f"The API could not be reached: {exc.reason}")
    except json.JSONDecodeError:
        return _error("BadResponse", "The API did not return JSON.")
    key = os.getenv("API_RESPONSE_KEY")
    return answer[key] if key and isinstance(answer, dict) and key in answer else answer


# ===== S/4HANA handler =====
"""S/4 Tool.

One container for what S/4HANA holds about an invoice, as two operations that
follow the agreed API contract:

    s4_get_invoice_reconciliation   API 1: reconciliation status, vendor, company
                                    code, purchasing organisation
    s4_get_payment_status           API 2: payment status, due date, and the
                                    payment transaction once settled

Both take the purchase order ID and the supplier invoice ID.

S4HANA_INTEGRATION_MODE decides where the answers come from. DISABLED (the default) uses the mock
records below, shaped as the contract sheet shows and marked source: "mock". LIVE calls the real
APIs, set up by the settings in the Live API access section, and marks them source: "s4hana".
Only _call_api1 and _call_api2 know the difference; the wrappers, and the agent behind them, do not.

The remittance details table inside transactionDetails is not confirmed yet. It
is not mocked, and nothing here reads it.
"""

import datetime


def _day(offset: int) -> str:
    """A contract-format date relative to today, so the mock scenarios never go stale."""
    return (datetime.date.today() + datetime.timedelta(days=offset)).strftime(DATE_FORMAT)


def _mock_records() -> dict:
    """Mock S/4 records keyed by (purchase order, supplier invoice).

    Each covers one branch of the flow:
        INV-10234  paid, with payment transaction details
        INV-55678  overdue; supplier is in SPVR and blocked
        INV-20001  scheduled, not yet due
        INV-30001  reconciling, so the payment is still being sent
        INV-40001  rejected
        INV-50001  overdue; supplier is not in SPVR
        INV-60001  overdue; supplier is in SPVR and not blocked
    Any other pair is not in S/4HANA.
    """
    def api1(status, vendor):
        return {"invoiceStatus": status, "vendor": vendor,
                "companyCode": "1000", "purchaseOrganisation": "2000"}

    def api2(status, due, **extra):
        return {"paymentStatus": status, "currentPaymentTerms": due,
                "currentDueDate": due, **extra}

    return {
        ("4500123456", "INV-10234"): (
            api1("Reconciled", "001235"),
            api2("Paid", _day(-20), transaction="PMT1234", transactionDetails={
                "Supplier": "Global Parts Inc",
                "Amount Paid": "12,500.00",
                "Payment Date": _day(-18),
                "Payment Method": "ACH",
                "Reference #": "REF-778821",
                "Originating Bank": "First National Bank",
                "Receiving Bank": "Metro Commerce Bank",
            }),
        ),
        ("4500987654", "INV-55678"): (api1("Reconciled", "001234"), api2("Scheduled", _day(-15))),
        ("4500200001", "INV-20001"): (api1("Reconciled", "001235"), api2("Scheduled", _day(20))),
        ("4500300001", "INV-30001"): (api1("Reconciling", "001235"), api2("Sending", _day(10))),
        ("4500400001", "INV-40001"): (api1("Rejected", "001235"), api2("Rejected", None)),
        ("4500500001", "INV-50001"): (api1("Reconciled", "009999"), api2("Scheduled", _day(-10))),
        ("4500600001", "INV-60001"): (api1("Reconciled", "001236"), api2("Scheduled", _day(-5))),
    }


def _not_found(po_id: str, invoice_id: str) -> dict:
    return {"error": {"code": "NotFound",
                      "message": f"No S/4HANA record for invoice {invoice_id} on purchase order {po_id}."}}


def _live() -> bool:
    return os.getenv("S4HANA_INTEGRATION_MODE", "DISABLED").strip().upper() == "LIVE"


def _source() -> str:
    return "s4hana" if _live() else "mock"


def _failed(raw: dict, system: str) -> dict | None:
    """What to tell the agent when the system could not answer, as opposed to having no such record."""
    error = raw.get("error")
    if isinstance(error, dict) and error.get("code") != "NotFound":
        return {"error": f"{system} could not answer: {error.get('code')}: {error.get('message')}",
                "source": _source()}
    return None


def _call_api1(po_id: str, invoice_id: str) -> dict:
    """API 1, invoice validation and reconciliation."""
    if _live():
        return live_call("API1_PATH", {"po_id": po_id, "supplier_invoice_id": invoice_id})
    record = _mock_records().get((po_id, invoice_id))
    return record[0] if record else _not_found(po_id, invoice_id)


def _call_api2(po_id: str, invoice_id: str) -> dict:
    """API 2, payment status determination."""
    if _live():
        return live_call("API2_PATH", {"po_id": po_id, "supplier_invoice_id": invoice_id})
    record = _mock_records().get((po_id, invoice_id))
    return record[1] if record else _not_found(po_id, invoice_id)


def s4_get_invoice_reconciliation(po_id: str, supplier_invoice_id: str) -> dict:
    """Is the invoice in S/4HANA, and is it reconciled?"""
    po, invoice = po_id.strip(), supplier_invoice_id.strip()
    raw = _call_api1(po, invoice)
    if failure := _failed(raw, "S/4HANA"):
        return failure
    if "error" in raw:
        return {"po_id": po, "supplier_invoice_id": invoice, "found": False,
                "present_in_s4": False, "source": _source(),
                "detail": raw["error"].get("message", "No record in S/4HANA.")}
    status = raw.get("invoiceStatus")
    return {
        "po_id": po,
        "supplier_invoice_id": invoice,
        "found": True,
        "present_in_s4": True,
        "invoice_status": status,
        # The status values are not final: Reconciled / Reconciling / Rejected, or
        # Reconciled / Not Reconciled. Only an exact "Reconciled" counts.
        "reconciled": str(status or "").strip().lower() == "reconciled",
        "vendor": raw.get("vendor"),
        "company_code": raw.get("companyCode"),
        "purchase_organisation": raw.get("purchaseOrganisation"),
        "source": _source(),
    }


def s4_get_payment_status(po_id: str, supplier_invoice_id: str) -> dict:
    """Is the invoice paid, when is it due, and what was the payment transaction?"""
    po, invoice = po_id.strip(), supplier_invoice_id.strip()
    raw = _call_api2(po, invoice)
    if failure := _failed(raw, "S/4HANA"):
        return failure
    if "error" in raw:
        return {"po_id": po, "supplier_invoice_id": invoice, "found": False,
                "present_in_s4": False, "source": _source(),
                "detail": raw["error"].get("message", "No payment record in S/4HANA.")}
    due = raw.get("currentDueDate")
    passed, days = _due_date_passed(due)
    return {
        "po_id": po,
        "supplier_invoice_id": invoice,
        "found": True,
        "present_in_s4": True,
        "payment_status": raw.get("paymentStatus"),
        "amount_paid": str(raw.get("paymentStatus") or "").strip().lower() == "paid",
        "current_payment_terms": raw.get("currentPaymentTerms"),
        "current_due_date": due,
        "due_date_passed": passed,
        "days_overdue": days,
        "as_of": datetime.date.today().isoformat(),
        "transaction_id": raw.get("transaction"),
        "transaction_details": raw.get("transactionDetails"),
        "source": _source(),
    }


def _due_date_passed(due: str | None):
    """Has the due date passed, and by how many days?

    Computed here rather than left to the agent. An agent has no reliable
    clock, and comparing two dates is arithmetic, not judgement. Returning
    as_of alongside makes the comparison auditable. The format is MM/DD/YYYY,
    as in the contract sheet's samples; the format and time zone are not yet
    confirmed, so an unreadable date gives None rather than a guess.
    """
    if not due:
        return None, None
    try:
        date = datetime.datetime.strptime(due, DATE_FORMAT).date()
    except ValueError:
        return None, None
    delta = (datetime.date.today() - date).days
    return delta > 0, max(delta, 0)


_TOOLS = {
    "s4_get_invoice_reconciliation": (s4_get_invoice_reconciliation, ("po_id", "supplier_invoice_id")),
    "s4_get_payment_status": (s4_get_payment_status, ("po_id", "supplier_invoice_id")),
}


def lambda_handler(event, context):
    return dispatch(_TOOLS, event, context)
