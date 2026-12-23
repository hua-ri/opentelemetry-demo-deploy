package demo;

import com.sun.net.httpserver.HttpServer;
import org.junit.jupiter.api.Test;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;

import java.io.IOException;
import java.net.InetSocketAddress;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

class DemoApplicationTests {
    @Test
    void healthReturnsUp() throws Exception {
        MockMvc mvc = MockMvcBuilders.standaloneSetup(new DemoController("java-a", "")).build();
        mvc.perform(get("/healthz"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("UP"));
    }

    @Test
    void successWithoutDownstreamReturnsOk() throws Exception {
        MockMvc mvc = MockMvcBuilders.standaloneSetup(new DemoController("java-a", "")).build();
        mvc.perform(get("/success").accept(MediaType.APPLICATION_JSON))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.service").value("java-a"))
                .andExpect(jsonPath("$.status").value("ok"));
    }

    @Test
    void downstreamErrorReturnsInternalServerError() throws Exception {
        HttpServer server = HttpServer.create(new InetSocketAddress(0), 0);
        server.createContext("/error", exchange -> {
            exchange.sendResponseHeaders(500, 0);
            exchange.close();
        });
        server.start();
        try {
            String url = "http://127.0.0.1:" + server.getAddress().getPort();
            MockMvc mvc = MockMvcBuilders.standaloneSetup(new DemoController("java-a", url)).build();
            mvc.perform(get("/error"))
                    .andExpect(status().isInternalServerError())
                    .andExpect(jsonPath("$.downstreamStatus").value(500));
        } finally {
            server.stop(0);
        }
    }
}
