package com.redhat.demo.ehurt;

import java.time.OffsetDateTime;
import java.util.ArrayDeque;
import java.util.Deque;
import java.util.LinkedHashMap;
import java.util.Map;

import jakarta.enterprise.context.ApplicationScoped;
import jakarta.ws.rs.Consumes;
import jakarta.ws.rs.GET;
import jakarta.ws.rs.HeaderParam;
import jakarta.ws.rs.POST;
import jakarta.ws.rs.Path;
import jakarta.ws.rs.Produces;
import jakarta.ws.rs.core.MediaType;
import org.eclipse.microprofile.config.inject.ConfigProperty;

/**
 * EHURT demo endpoint that simulates secured downstream REST processing.
 */
@Path("/api/process")
@ApplicationScoped
public class EhurtResource {

    private final Deque<Map<String, Object>> lastRequests = new ArrayDeque<>();

    @ConfigProperty(name = "ehurt.require-bearer")
    boolean requireBearer;

    @POST
    @Consumes(MediaType.APPLICATION_JSON)
    @Produces(MediaType.APPLICATION_JSON)
    public Map<String, Object> process(@HeaderParam("Authorization") String authorization, Map<String, Object> body) {
        // Optional auth hardening for environments where token enforcement is required.
        if (requireBearer && (authorization == null || !authorization.startsWith("Bearer "))) {
            throw new IllegalArgumentException("Missing Bearer token.");
        }

        String correlationId = str(body.get("correlationId"));
        String eventType = str(body.get("eventType"));
        String sourceSystem = str(body.get("sourceSystem"));

        Map<String, Object> stored = new LinkedHashMap<>();
        stored.put("correlationId", correlationId);
        stored.put("eventType", eventType);
        stored.put("sourceSystem", sourceSystem);
        stored.put("payload", body.get("payload"));
        stored.put("receivedAt", OffsetDateTime.now().toString());

        // Keep a bounded in-memory history for demo inspection endpoints.
        lastRequests.addFirst(stored);
        while (lastRequests.size() > 50) {
            lastRequests.removeLast();
        }

        Map<String, Object> response = new LinkedHashMap<>();
        response.put("status", "SUCCESS");
        response.put("target", "EHURT");
        response.put("correlationId", correlationId);
        response.put("processedAt", OffsetDateTime.now().toString());
        return response;
    }

    @GET
    @Path("/received")
    @Produces(MediaType.APPLICATION_JSON)
    public Deque<Map<String, Object>> received() {
        return lastRequests;
    }

    private String str(Object value) {
        return value == null ? null : String.valueOf(value);
    }
}
