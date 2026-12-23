package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"syscall"
	"time"

	"go.opentelemetry.io/contrib/instrumentation/net/http/otelhttp"
	"go.opentelemetry.io/otel"
	"go.opentelemetry.io/otel/codes"
	"go.opentelemetry.io/otel/exporters/otlp/otlptrace/otlptracegrpc"
	"go.opentelemetry.io/otel/propagation"
	"go.opentelemetry.io/otel/sdk/resource"
	sdktrace "go.opentelemetry.io/otel/sdk/trace"
	"go.opentelemetry.io/otel/trace"
)

type config struct {
	ServiceName   string
	DownstreamURL string
}

type response struct {
	Service          string `json:"service"`
	Status           string `json:"status"`
	TraceID          string `json:"traceId"`
	DownstreamStatus int    `json:"downstreamStatus,omitempty"`
}

func main() {
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	cfg := config{
		ServiceName:   env("SERVICE_NAME", "go-demo"),
		DownstreamURL: os.Getenv("DOWNSTREAM_URL"),
	}

	if os.Getenv("OTEL_SDK_DISABLED") != "true" {
		shutdown, err := setupOTel(ctx)
		if err != nil {
			log.Fatal(err)
		}
		defer func() {
			shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
			defer cancel()
			if err := shutdown(shutdownCtx); err != nil {
				log.Printf("OTel shutdown failed: %v", err)
			}
		}()
	} else {
		otel.SetTextMapPropagator(propagation.TraceContext{})
	}

	server := &http.Server{
		Addr:              ":" + env("PORT", "8080"),
		Handler:           newHandler(cfg, tracedClient()),
		ReadHeaderTimeout: 5 * time.Second,
	}
	go func() {
		if err := server.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Fatal(err)
		}
	}()

	<-ctx.Done()
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := server.Shutdown(shutdownCtx); err != nil {
		log.Printf("HTTP shutdown failed: %v", err)
	}
}

func setupOTel(ctx context.Context) (func(context.Context) error, error) {
	exporter, err := otlptracegrpc.New(ctx)
	if err != nil {
		return nil, err
	}
	res, err := resource.New(ctx,
		resource.WithFromEnv(),
		resource.WithTelemetrySDK(),
		resource.WithProcess(),
	)
	if err != nil {
		return nil, err
	}
	provider := sdktrace.NewTracerProvider(
		sdktrace.WithBatcher(exporter),
		sdktrace.WithResource(res),
	)
	otel.SetTracerProvider(provider)
	otel.SetTextMapPropagator(propagation.NewCompositeTextMapPropagator(
		propagation.TraceContext{}, propagation.Baggage{},
	))
	return provider.Shutdown, nil
}

func tracedClient() *http.Client {
	return &http.Client{
		Transport: otelhttp.NewTransport(http.DefaultTransport),
		Timeout:   10 * time.Second,
	}
}

func newHandler(cfg config, client *http.Client) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("/healthz", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_, _ = io.WriteString(w, `{"status":"UP"}`)
	})
	mux.HandleFunc("/success", func(w http.ResponseWriter, r *http.Request) {
		handleRequest(w, r, cfg, client, false)
	})
	mux.HandleFunc("/error", func(w http.ResponseWriter, r *http.Request) {
		handleRequest(w, r, cfg, client, true)
	})
	return otelhttp.NewHandler(mux, cfg.ServiceName)
}

func handleRequest(w http.ResponseWriter, r *http.Request, cfg config, client *http.Client, fail bool) {
	statusCode := http.StatusOK
	downstreamStatus := 0
	if cfg.DownstreamURL != "" {
		req, err := http.NewRequestWithContext(r.Context(), http.MethodGet, cfg.DownstreamURL+pathFor(fail), nil)
		if err != nil {
			statusCode = http.StatusInternalServerError
		} else {
			resp, err := client.Do(req)
			if err != nil {
				statusCode = http.StatusBadGateway
			} else {
				downstreamStatus = resp.StatusCode
				_ = resp.Body.Close()
				if resp.StatusCode >= 500 {
					statusCode = http.StatusInternalServerError
				} else if resp.StatusCode >= 400 {
					statusCode = http.StatusBadGateway
				}
			}
		}
	} else if fail {
		statusCode = http.StatusInternalServerError
	}

	span := trace.SpanFromContext(r.Context())
	if statusCode >= 500 {
		err := fmt.Errorf("request failed with status %d", statusCode)
		span.RecordError(err)
		span.SetStatus(codes.Error, err.Error())
	}
	traceID := span.SpanContext().TraceID().String()
	result := response{
		Service:          cfg.ServiceName,
		Status:           statusText(statusCode),
		TraceID:          traceID,
		DownstreamStatus: downstreamStatus,
	}
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("X-Trace-Id", traceID)
	w.WriteHeader(statusCode)
	if err := json.NewEncoder(w).Encode(result); err != nil {
		log.Printf("encode response failed: %v", err)
	}
	writeLog(r, cfg.ServiceName, statusCode)
}

func pathFor(fail bool) string {
	if fail {
		return "/error"
	}
	return "/success"
}

func statusText(code int) string {
	if code >= 400 {
		return "error"
	}
	return "ok"
}

func writeLog(r *http.Request, service string, statusCode int) {
	span := trace.SpanFromContext(r.Context()).SpanContext()
	entry := map[string]string{
		"level":    "info",
		"message":  "request completed",
		"service":  service,
		"path":     r.URL.Path,
		"status":   strconv.Itoa(statusCode),
		"trace_id": span.TraceID().String(),
		"span_id":  span.SpanID().String(),
	}
	data, err := json.Marshal(entry)
	if err != nil {
		log.Printf("encode log failed: %v", err)
		return
	}
	log.Print(string(data))
}

func env(key, fallback string) string {
	if value := os.Getenv(key); value != "" {
		return value
	}
	return fallback
}
