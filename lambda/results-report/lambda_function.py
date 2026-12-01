"""The results endpoint: what the pipeline concluded for each mail, and why.

A read-only Lambda, reached through a Function URL or invoked directly. It runs
the same query as scripts/show_results.py, so a tester who cannot run the
script sees the same thing.

    GET <url>                     every mail, as JSON
    GET <url>?format=csv          the same rows as a spreadsheet
    GET <url>?case=PSQ-2026-000012  the full detail for one case: classification,
                                  findings, routing and the draft reply

The same parameters work in a direct invocation: {"queryStringParameters": {...}}
or the bare {"case": "..."} form.

{"export": "1"} writes the report to the results bucket instead, as a CSV and as JSON
(results/latest.csv and results/latest.json, and the day's copies under results/daily/), with what
the pipeline stored for each mail added as columns. The scheduler does this every 15 minutes, so
people read a file in S3, where access is controlled by the bucket's permissions.

It only reads. With the database as the source, the database user needs SELECT on the ps
tables, which it already has, and the function's role needs rds-db:connect. With
RESULTS_SOURCE=s3 it needs no database: it reads the JSON record the workflow leaves for each
mail under records/ in the results bucket, and the role needs s3:ListBucket and s3:GetObject there.

Environment:
    RESULTS_SOURCE  db (the default) or s3
    AURORA_HOST   cluster endpoint (db only)
    AURORA_DB     database name, defaults to appdb (db only)
    AURORA_USER   database user, defaults to integ_app (db only)
    RESULTS_BUCKET  the bucket the export is written to, and the records are read from
    RECORDS_PREFIX  where the records are, defaults to records/ (s3 only)
"""

import json
import logging
import os
from datetime import datetime, timezone
from typing import Any, Dict, List

import boto3

from results import (
    CASE_SQL, COLUMNS, LIST_SQL, by_arrival, case_detail, fetch, record_to_row, summarise, to_csv,
)
from database import Database

logger = logging.getLogger()
logger.setLevel(logging.INFO)

# A database that has been idle can time out on the first connection and answer
# the second. One retry covers it, rather than handing the caller an error.
ATTEMPTS = 2

_database: Database | None = None


def _get_database() -> Database:
    global _database
    if _database is None:
        _database = Database()
    return _database


def _query(sql: str, params: tuple = ()):
    for attempt in range(1, ATTEMPTS + 1):
        try:
            return fetch(_get_database(), sql, params)
        except Exception as exc:
            logger.warning("Results query failed (attempt %d of %d): %s", attempt, ATTEMPTS, exc)
            _get_database().close()
            if attempt == ATTEMPTS:
                raise


def uses_s3_records() -> bool:
    """RESULTS_SOURCE=s3 reads the per-mail records the workflow leaves in S3; the default is the database."""
    source = os.getenv("RESULTS_SOURCE", "db").strip().lower()
    if source not in ("db", "s3"):
        raise ValueError(f"RESULTS_SOURCE must be db or s3, not {source!r}")
    return source == "s3"


def _records() -> List[Dict[str, Any]]:
    """Every per-mail record under RECORDS_PREFIX in the results bucket. A file that cannot be read is logged and left out."""
    client, bucket = boto3.client("s3"), os.environ["RESULTS_BUCKET"]
    prefix = os.getenv("RECORDS_PREFIX", "records/")
    records = []
    for page in client.get_paginator("list_objects_v2").paginate(Bucket=bucket, Prefix=prefix):
        for item in page.get("Contents", []):
            if not item["Key"].endswith(".json"):
                continue
            try:
                records.append(json.loads(client.get_object(Bucket=bucket, Key=item["Key"])["Body"].read()))
            except Exception as exc:
                logger.error("Could not read the record %s: %s", item["Key"], exc)
    return records


def _raws(sql: str = LIST_SQL, case: str | None = None) -> List[Dict[str, Any]]:
    """The rows to report, from the database or from the S3 records, oldest mail first."""
    if not uses_s3_records():
        return _query(sql, (case,) if case else ())
    rows = sorted((record_to_row(record) for record in _records()), key=by_arrival)
    return [row for row in rows if not case or row["case_number"] == case]


def parameters(event: Any) -> Dict[str, str]:
    """The query parameters, from a Function URL request or a direct invocation."""
    event = event if isinstance(event, dict) else {}
    found = event.get("queryStringParameters") or {k: v for k, v in event.items() if isinstance(v, str)}
    return {k: str(v) for k, v in found.items()}


def _respond(status: int, body: str, content_type: str = "application/json") -> Dict[str, Any]:
    return {"statusCode": status, "headers": {"Content-Type": f"{content_type}; charset=utf-8"}, "body": body}


def _json(status: int, payload: Any) -> Dict[str, Any]:
    return _respond(status, json.dumps(payload, default=str, indent=2))


def export(rows: List[Dict[str, Any]]) -> Dict[str, Any]:
    """Write the report to the results bucket as a CSV and as JSON, for a spreadsheet and for a screen: the latest, and the day's copy."""
    day = f"{datetime.now(timezone.utc):%Y-%m-%d}"
    files = {
        "results/latest.csv": (to_csv(rows, COLUMNS).encode("utf-8"), "text/csv; charset=utf-8"),
        f"results/daily/{day}.csv": (to_csv(rows, COLUMNS).encode("utf-8"), "text/csv; charset=utf-8"),
    }
    document = json.dumps({"count": len(rows), "mails": rows}, default=str, ensure_ascii=False).encode("utf-8")
    files["results/latest.json"] = files[f"results/daily/{day}.json"] = (document, "application/json; charset=utf-8")
    for key, (body, content_type) in files.items():
        boto3.client("s3").put_object(Bucket=os.environ["RESULTS_BUCKET"], Key=key, Body=body, ContentType=content_type)
    return {"exported": len(rows), "keys": list(files)}


def lambda_handler(event: Any, context: Any = None) -> Dict[str, Any]:
    params = parameters(event)

    if params.get("case"):
        rows = _raws(CASE_SQL, params["case"])
        if not rows:
            return _json(404, {"error": f"No case numbered {params['case']}."})
        return _json(200, {"case": params["case"], "mails": [case_detail(raw) for raw in rows]})

    raws = _raws()
    if params.get("export"):
        return _json(200, export([summarise(raw, outputs=True) for raw in raws]))
    rows = [summarise(raw) for raw in raws]
    if params.get("format") == "csv":
        return _respond(200, to_csv(rows), "text/csv")
    return _json(200, {"count": len(rows), "mails": rows})
