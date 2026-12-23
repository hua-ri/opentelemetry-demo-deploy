package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"go.opentelemetry.io/contrib/instrumentation/net/http/otelhttp"
	"go.opentelemetry.io/otel"
	"go.opentelemetry.io/otel/codes"
	"go.opentelemetry.io/otel/propagation"
	sdktrace "go.opentelemetry.io/otel/sdk/trace"
	"go.opentelemetry.io/otel/sdk/trace/tracetest"
	"go.opentelemetry.io/otel/trace"
)

func setupSpans(t *testing.T) *tracetest.SpanRecorder {
	t.Helper()
	recorder := tracetest.NewSpanRecorder()
	provider := sdktrace.NewTracerProvider(sdktrace.WithSpanProcessor(recorder))
	otel.SetTracerProvider(provider)
	otel.SetTextMapPropagator(propagation.NewCompositeTextMapPropagator(
		propagation.TraceContext{}, propagation.Baggage{},
	))
	t.Cleanup(func() {
		if err := provider.Shutdown(context.Background()); err != nil {
			t.Fatal(err)
		}
	})
	return recorder
}

func newTestClient() *http.Client {
	return &http.Client{Transport: otelhttp.NewTransport(http.DefaultTransport)}
}

func TestHealth(t *testing.T) {
	setupSpans(t)
	req := httptest.NewRequest(http.MethodGet, "/healthz", nil)
	resp := httptest.NewRecorder()
	newHandler(config{ServiceName: "go-b"}, newTestClient()).ServeHTTP(resp, req)
	if resp.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d", resp.Code)
	}
}

func TestSuccessWithoutDownstream(t *testing.T) {
	setupSpans(t)
	req := httptest.NewRequest(http.MethodGet, "/success", nil)
	resp := httptest.NewRecorder()
	newHandler(config{ServiceName: "go-c"}, newTestClient()).ServeHTTP(resp, req)

	if resp.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d: %s", resp.Code, resp.Body.String())
	}
	if resp.Header().Get("X-Trace-Id") == "" {
		t.Fatal("expected X-Trace-Id")
	}
	var body response
	if err := json.Unmarshal(resp.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	if body.Service != "go-c" || body.TraceID != resp.Header().Get("X-Trace-Id") {
		t.Fatalf("unexpected response: %+v", body)
	}
}

func TestTracePropagatesAcrossServices(t *testing.T) {
	recorder := setupSpans(t)
	downstream := httptest.NewServer(newHandler(config{ServiceName: "go-c"}, newTestClient()))
	defer downstream.Close()
	upstream := httptest.NewServer(newHandler(config{
		ServiceName:   "go-b",
		DownstreamURL: downstream.URL,
	}, newTestClient()))
	defer upstream.Close()

	resp, err := upstream.Client().Get(upstream.URL + "/success")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("expected 200, got %d", resp.StatusCode)
	}

	spans := recorder.Ended()
	var bServer, bClient, cServer sdktrace.ReadOnlySpan
	var servers []sdktrace.ReadOnlySpan
	for _, span := range spans {
		if span.SpanKind() == trace.SpanKindClient {
			bClient = span
		}
		if span.SpanKind() == trace.SpanKindServer {
			servers = append(servers, span)
		}
	}
	if bClient != nil {
		for _, span := range servers {
			if span.Parent().SpanID() == bClient.SpanContext().SpanID() {
				cServer = span
			} else {
				bServer = span
			}
		}
	}
	if bServer == nil || bClient == nil || cServer == nil {
		t.Fatalf("missing spans: %#v", spans)
	}
	if bServer.SpanContext().TraceID() != bClient.SpanContext().TraceID() ||
		bServer.SpanContext().TraceID() != cServer.SpanContext().TraceID() {
		t.Fatal("expected one Trace ID across both services")
	}
	if bClient.Parent().SpanID() != bServer.SpanContext().SpanID() {
		t.Fatal("client span must be a child of go-b server span")
	}
	if cServer.Parent().SpanID() != bClient.SpanContext().SpanID() {
		t.Fatal("go-c server span must be a child of go-b client span")
	}
}

func TestDownstreamErrorMarksTrace(t *testing.T) {
	recorder := setupSpans(t)
	downstream := httptest.NewServer(newHandler(config{ServiceName: "go-c"}, newTestClient()))
	defer downstream.Close()
	upstream := httptest.NewServer(newHandler(config{
		ServiceName:   "go-b",
		DownstreamURL: downstream.URL,
	}, newTestClient()))
	defer upstream.Close()

	resp, err := upstream.Client().Get(upstream.URL + "/error")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusInternalServerError {
		t.Fatalf("expected 500, got %d", resp.StatusCode)
	}

	var clientError bool
	serverErrors := 0
	for _, span := range recorder.Ended() {
		if span.SpanKind() == trace.SpanKindClient && span.Status().Code == codes.Error {
			clientError = true
		}
		if span.SpanKind() == trace.SpanKindServer && span.Status().Code == codes.Error {
			serverErrors++
		}
	}
	if !clientError || serverErrors != 2 {
		t.Fatalf("expected client and two server errors, got client=%v servers=%d", clientError, serverErrors)
	}
}
