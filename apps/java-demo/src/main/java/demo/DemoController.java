package demo;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.LinkedHashMap;
import java.util.Map;

@RestController
public class DemoController {
    private static final Logger LOGGER = LoggerFactory.getLogger(DemoController.class);

    private final String serviceName;
    private final String downstreamUrl;
    private final HttpClient client;

    public DemoController(
            @Value("${SERVICE_NAME:java-demo}") String serviceName,
            @Value("${DOWNSTREAM_URL:}") String downstreamUrl) {
        this.serviceName = serviceName;
        this.downstreamUrl = downstreamUrl;
        this.client = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(3)).build();
    }

    @GetMapping("/healthz")
    public Map<String, String> health() {
        return Map.of("status", "UP");
    }

    @GetMapping("/success")
    public ResponseEntity<Map<String, Object>> success() {
        return handle(false);
    }

    @GetMapping("/error")
    public ResponseEntity<Map<String, Object>> error() {
        return handle(true);
    }

    private ResponseEntity<Map<String, Object>> handle(boolean fail) {
        int status = 200;
        int downstreamStatus = 0;
        if (!downstreamUrl.isBlank()) {
            try {
                HttpRequest request = HttpRequest.newBuilder()
                        .uri(URI.create(downstreamUrl + (fail ? "/error" : "/success")))
                        .timeout(Duration.ofSeconds(10))
                        .GET()
                        .build();
                HttpResponse<Void> response = client.send(request, HttpResponse.BodyHandlers.discarding());
                downstreamStatus = response.statusCode();
                if (downstreamStatus >= 500) {
                    status = 500;
                } else if (downstreamStatus >= 400) {
                    status = 502;
                }
            } catch (Exception e) {
                status = 502;
            }
        } else if (fail) {
            status = 500;
        }

        Map<String, Object> body = new LinkedHashMap<>();
        body.put("service", serviceName);
        body.put("status", status >= 400 ? "error" : "ok");
        if (downstreamStatus != 0) {
            body.put("downstreamStatus", downstreamStatus);
        }
        LOGGER.info("request completed service={} path={} status={}", serviceName, fail ? "/error" : "/success", status);
        return ResponseEntity.status(status).body(body);
    }
}
