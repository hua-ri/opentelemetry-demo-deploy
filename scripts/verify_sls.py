import json
import sys


REQUIRED_SERVICES = {"java-a", "go-b", "go-c"}


def value(row, *names):
    lowered = {str(key).lower(): val for key, val in row.items()}
    for name in names:
        if name.lower() in lowered:
            return lowered[name.lower()]
    resources = row.get("resources") or row.get("resource") or {}
    if isinstance(resources, str):
        try:
            resources = json.loads(resources)
        except json.JSONDecodeError:
            resources = {}
    if isinstance(resources, dict):
        lowered = {str(key).lower(): val for key, val in resources.items()}
        for name in names:
            if name.lower() in lowered:
                return lowered[name.lower()]
    return None


def entries(payload):
    if isinstance(payload, list):
        return payload
    if isinstance(payload, dict):
        for key in ("logs", "data", "result"):
            if isinstance(payload.get(key), list):
                return payload[key]
    raise ValueError("unsupported SLS response structure")


def service(row):
    return value(row, "serviceName", "service.name", "service")


def kind(row):
    raw = str(value(row, "spanKind", "kind") or "").upper()
    if raw in {"2", "SERVER", "SPAN_KIND_SERVER"}:
        return "SERVER"
    if raw in {"3", "CLIENT", "SPAN_KIND_CLIENT"}:
        return "CLIENT"
    return raw


def is_error(row):
    raw = str(value(row, "statusCode", "status.code", "status") or "").upper()
    return raw in {"2", "ERROR", "STATUS_CODE_ERROR", "TRUE"}


def validate_trace(payload, trace_id, expect_error):
    rows = entries(payload)
    if not rows:
        raise ValueError(f"Trace {trace_id} has no SLS rows")

    for row in rows:
        actual = value(row, "traceID", "traceId", "trace_id")
        if actual and actual != trace_id:
            raise ValueError("SLS returned a row from another Trace")

    services = {service(row) for row in rows}
    missing = REQUIRED_SERVICES - services
    if missing:
        raise ValueError(f"missing services: {sorted(missing)}; got {sorted(services)}")

    links = 0
    for client in rows:
        if kind(client) != "CLIENT":
            continue
        client_service = service(client)
        client_span = value(client, "spanID", "spanId", "span_id")
        for server in rows:
            if kind(server) != "SERVER" or service(server) == client_service:
                continue
            parent = value(server, "parentSpanID", "parentSpanId", "parent_span_id")
            if parent == client_span:
                links += 1
    if links < 2:
        raise ValueError(f"expected at least two cross-service Client/Server links, got {links}")

    has_error = any(is_error(row) for row in rows)
    if expect_error and not has_error:
        raise ValueError("no Error span found")
    if not expect_error and has_error:
        raise ValueError("success Trace unexpectedly contains an Error span")


if __name__ == "__main__":
    if len(sys.argv) != 5:
        raise SystemExit("usage: verify_sls.py <payload.json> <trace-id> <success|error> <evidence.json>")
    payload_path, trace_id, mode, evidence_path = sys.argv[1:]
    with open(payload_path, encoding="utf-8") as handle:
        payload = json.load(handle)
    validate_trace(payload, trace_id, mode == "error")
    with open(evidence_path, "w", encoding="utf-8") as handle:
        json.dump({"traceId": trace_id, "mode": mode, "result": "PASS", "rows": payload}, handle, indent=2)
    print(f"PASS: SLS Trace {trace_id} contains java-a, go-b, go-c, two cross-service links, and expected status.")
