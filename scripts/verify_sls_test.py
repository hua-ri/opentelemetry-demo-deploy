import unittest

from verify_sls import validate_trace


def row(service, span, parent, kind, name, status="STATUS_CODE_UNSET"):
    return {
        "traceID": "abc123",
        "spanID": span,
        "parentSpanID": parent,
        "serviceName": service,
        "spanKind": kind,
        "spanName": name,
        "statusCode": status,
    }


class ValidateTraceTest(unittest.TestCase):
    def test_complete_java_go_trace(self):
        rows = [
            row("java-a", "a-server", "", "SERVER", "GET /success"),
            row("java-a", "a-client", "a-server", "CLIENT", "GET"),
            row("go-b", "b-server", "a-client", "SERVER", "GET /success"),
            row("go-b", "b-client", "b-server", "CLIENT", "GET"),
            row("go-c", "c-server", "b-client", "SERVER", "GET /success"),
        ]
        validate_trace(rows, "abc123", expect_error=False)

    def test_missing_service_fails(self):
        rows = [row("java-a", "a-server", "", "SERVER", "GET /success")]
        with self.assertRaisesRegex(ValueError, "missing services"):
            validate_trace(rows, "abc123", expect_error=False)

    def test_error_requires_error_status(self):
        rows = [
            row("java-a", "a-server", "", "SERVER", "GET /error"),
            row("java-a", "a-client", "a-server", "CLIENT", "GET"),
            row("go-b", "b-server", "a-client", "SERVER", "GET /error"),
            row("go-b", "b-client", "b-server", "CLIENT", "GET"),
            row("go-c", "c-server", "b-client", "SERVER", "GET /error"),
        ]
        with self.assertRaisesRegex(ValueError, "no Error span"):
            validate_trace(rows, "abc123", expect_error=True)
        rows[-1]["statusCode"] = "STATUS_CODE_ERROR"
        validate_trace(rows, "abc123", expect_error=True)


if __name__ == "__main__":
    unittest.main()
