package com.redhat.integrationhub.routes;

import java.time.OffsetDateTime;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

import com.redhat.integrationhub.model.CanonicalMessage;
import com.redhat.integrationhub.model.RouteStatusEvent;
import com.redhat.integrationhub.service.MessageContractMapper;
import jakarta.enterprise.context.ApplicationScoped;
import jakarta.inject.Inject;
import org.apache.camel.Exchange;
import org.apache.camel.ProducerTemplate;
import org.apache.camel.builder.RouteBuilder;

/**
 * API entrypoints and route status persistence/query routes.
 *
 * <p>Exposes async and sync dispatch APIs, persists status changes, and provides
 * operational lookup endpoints consumed by API management and clients.
 */
@ApplicationScoped
public class StatusAndApiRoutes extends RouteBuilder {

    @Inject
    ProducerTemplate producerTemplate;
    @Inject
    MessageContractMapper contractMapper;

    @Override
    public void configure() {
        // Standard error envelope for validation and request contract failures.
        onException(IllegalArgumentException.class)
            .handled(true)
            .setHeader(Exchange.HTTP_RESPONSE_CODE, constant(400))
            .process(exchange -> {
                Exception ex = exchange.getProperty(Exchange.EXCEPTION_CAUGHT, Exception.class);
                Map<String, Object> error = new LinkedHashMap<>();
                error.put("error", "Bad Request");
                error.put("message", ex == null ? "Invalid request" : ex.getMessage());
                exchange.getMessage().setBody(error);
            })
            .marshal().json()
            .setHeader(Exchange.CONTENT_TYPE, constant("application/json"));

        // Step 6 + 7: Collect route statuses and persist to datastore
        from("seda:route-status?concurrentConsumers=2")
            .routeId("camel-route-status")
            .process(exchange -> {
                RouteStatusEvent event = exchange.getMessage().getBody(RouteStatusEvent.class);
                exchange.getMessage().setHeader("correlation_id", event.getCorrelationId());
                exchange.getMessage().setHeader("route_id", event.getRouteId());
                exchange.getMessage().setHeader("target_system", event.getTarget());
                exchange.getMessage().setHeader("status", event.getStatus());
                exchange.getMessage().setHeader("details", event.getDetails());
                exchange.getMessage().setHeader("updated_at", event.getUpdatedAt().toString());
            })
            .to("sql:{{status.upsert-sql}}?dataSource=#statusDataSource")
            .log("Status stored for correlationId=${header.correlation_id}, route=${header.route_id}, status=${header.status}");

        // Step 8: Sync HTTP response for 3scale/API callers
        restConfiguration()
            .component("platform-http")
            .contextPath("/api")
            .bindingMode(org.apache.camel.model.rest.RestBindingMode.off);

        rest("/integration")
            .post("/dispatch/{target}")
            .routeId("api-dispatch-route")
            .to("direct:dispatch-message")
            .post("/dispatch-sync/{target}")
            .routeId("api-dispatch-sync-route")
            .to("direct:dispatch-sync-message")
            .post("/route-status")
            .routeId("api-route-status-callback")
            .to("direct:ingest-route-status")
            .get("/status/{correlationId}")
            .routeId("api-get-status")
            .to("direct:query-status")
            .get("/status/{correlationId}/latest")
            .routeId("api-get-status-summary")
            .to("direct:query-status-summary");

        from("timer:status-schema-init?repeatCount=1&delay=1000")
            .routeId("status-schema-init")
            .choice()
                .when(simple("{{status.init.enabled}} == 'true'"))
                    .to("sql:{{status.create-table-sql}}?dataSource=#statusDataSource")
                    .to("sql:{{status.create-index-sql}}?dataSource=#statusDataSource")
                    .to("sql:{{status.create-unique-sql}}?dataSource=#statusDataSource")
            .end();

        from("direct:dispatch-message-core")
            .routeId("dispatch-message-core-route")
            .process(exchange -> {
                String target = exchange.getMessage().getHeader("target", String.class);
                if (target == null || target.isBlank()) {
                    throw new IllegalArgumentException("Path parameter 'target' is required (ocipi, d7i, ehurt).");
                }
                String normalized = normalizeTarget(target);

                String correlationId = exchange.getMessage().getHeader("X-Correlation-Id", String.class);
                if (correlationId == null || correlationId.isBlank()) {
                    correlationId = exchange.getExchangeId();
                }

                exchange.getMessage().setHeader("correlationId", correlationId);
                exchange.getMessage().setHeader("normalizedTarget", normalized);
                exchange.getMessage().setHeader("expectedRouteId", routeIdForTarget(normalized));
                exchange.getMessage().setHeader("kafka.KEY", correlationId);
                CanonicalMessage canonical = contractMapper.toCanonical(
                    exchange.getMessage().getBody(String.class),
                    correlationId,
                    normalized
                );
                exchange.getMessage().setHeader("eventType", canonical.getEventType());
                exchange.getMessage().setHeader("sourceSystem", canonical.getSourceSystem());
                exchange.getMessage().setBody(contractMapper.toJson(canonical));
            })
            .choice()
                .when(simple("${header.normalizedTarget} == 'ocipi'"))
                    .to("kafka:{{kafka.topic.consumer1}}?brokers={{kafka.bootstrap-servers}}")
                .when(simple("${header.normalizedTarget} == 'd7i'"))
                    .to("kafka:{{kafka.topic.consumer2}}?brokers={{kafka.bootstrap-servers}}")
                .when(simple("${header.normalizedTarget} == 'ehurt'"))
                    .to("kafka:{{kafka.topic.consumer3}}?brokers={{kafka.bootstrap-servers}}")
                .otherwise()
                    .throwException(new IllegalArgumentException("Unsupported target. Use one of: ocipi, d7i, ehurt."))
            .end()
            .process(exchange -> {
                RouteStatusEvent event = new RouteStatusEvent();
                event.setCorrelationId(exchange.getMessage().getHeader("correlationId", String.class));
                event.setRouteId("api-dispatch-route");
                event.setTarget(exchange.getMessage().getHeader("normalizedTarget", String.class).toUpperCase());
                event.setStatus("ACCEPTED");
                event.setDetails("Message dispatched to Kafka topic");
                event.setUpdatedAt(OffsetDateTime.now());
                producerTemplate.sendBody("seda:route-status", event);

                Map<String, Object> response = new LinkedHashMap<>();
                response.put("correlationId", event.getCorrelationId());
                response.put("target", event.getTarget());
                response.put("status", event.getStatus());
                exchange.getMessage().setBody(response);
                exchange.getMessage().setHeader(Exchange.CONTENT_TYPE, "application/json");
            });

        from("direct:dispatch-message")
            .routeId("dispatch-message-route")
            .to("direct:dispatch-message-core")
            .setHeader(Exchange.HTTP_RESPONSE_CODE, constant(202))
            .marshal().json()
            .setHeader(Exchange.CONTENT_TYPE, constant("application/json"));

        from("direct:dispatch-sync-message")
            .routeId("dispatch-sync-message-route")
            .to("direct:dispatch-message-core")
            .process(exchange -> {
                String correlationId = exchange.getMessage().getHeader("correlationId", String.class);
                String target = exchange.getMessage().getHeader("normalizedTarget", String.class);
                String expectedRouteId = exchange.getMessage().getHeader("expectedRouteId", String.class);

                String timeoutHeader = exchange.getMessage().getHeader("X-Timeout-Ms", String.class);
                long timeoutMs = timeoutHeader == null || timeoutHeader.isBlank()
                    ? Long.parseLong(exchange.getContext().resolvePropertyPlaceholders("{{status.sync.timeout-ms}}"))
                    : Long.parseLong(timeoutHeader);
                long pollMs = Long.parseLong(exchange.getContext().resolvePropertyPlaceholders("{{status.sync.poll-interval-ms}}"));
                long deadline = System.currentTimeMillis() + timeoutMs;

                Map<String, Object> latest = null;
                // Poll status store until terminal state or timeout.
                while (System.currentTimeMillis() < deadline) {
                    Map<String, Object> headers = Map.of(
                        "correlation_id", correlationId,
                        "route_id", expectedRouteId
                    );
                    @SuppressWarnings("unchecked")
                    List<Map<String, Object>> rows = producerTemplate.requestBodyAndHeaders(
                        "sql:{{status.select-route-latest-sql}}?dataSource=#statusDataSource&outputType=SelectList",
                        null,
                        headers,
                        List.class
                    );

                    if (rows != null && !rows.isEmpty()) {
                        latest = rows.get(0);
                        String status = String.valueOf(latest.get("status"));
                        if ("SUCCESS".equalsIgnoreCase(status) || "FAILED".equalsIgnoreCase(status)) {
                            break;
                        }
                    }

                    @SuppressWarnings("unchecked")
                    List<Map<String, Object>> overallRows = producerTemplate.requestBodyAndHeaders(
                        "sql:{{status.select-sql}}?dataSource=#statusDataSource&outputType=SelectList",
                        null,
                        Map.of("correlation_id", correlationId),
                        List.class
                    );
                    if (overallRows != null && !overallRows.isEmpty()) {
                        Map<String, Object> latestOverall = overallRows.get(0);
                        String latestOverallStatus = String.valueOf(latestOverall.get("status"));
                        if ("FAILED".equalsIgnoreCase(latestOverallStatus)) {
                            latest = latestOverall;
                            break;
                        }
                    }
                    Thread.sleep(pollMs);
                }

                Map<String, Object> response = new LinkedHashMap<>();
                response.put("correlationId", correlationId);
                response.put("target", target.toUpperCase(Locale.ROOT));

                if (latest == null) {
                    response.put("status", "TIMEOUT");
                    response.put("message", "No terminal route status before timeout");
                    exchange.getMessage().setHeader(Exchange.HTTP_RESPONSE_CODE, 504);
                } else {
                    String status = String.valueOf(latest.get("status"));
                    response.put("status", status);
                    response.put("routeId", latest.get("route_id"));
                    response.put("details", latest.get("details"));
                    response.put("updatedAt", latest.get("updated_at"));
                    exchange.getMessage().setHeader(Exchange.HTTP_RESPONSE_CODE, "SUCCESS".equalsIgnoreCase(status) ? 200 : 502);
                }
                exchange.getMessage().setBody(response);
            })
            .marshal().json()
            .setHeader(Exchange.CONTENT_TYPE, constant("application/json"));

        from("direct:ingest-route-status")
            .routeId("ingest-route-status-route")
            .unmarshal().json()
            .process(exchange -> {
                @SuppressWarnings("unchecked")
                Map<String, Object> payload = exchange.getMessage().getBody(Map.class);
                if (payload == null) {
                    throw new IllegalArgumentException("JSON payload is required.");
                }

                String correlationId = str(payload.get("correlationId"));
                String routeId = str(payload.get("routeId"));
                String target = str(payload.get("target"));
                String status = str(payload.get("status"));
                String details = str(payload.get("details"));
                if (correlationId == null || routeId == null || target == null || status == null) {
                    throw new IllegalArgumentException("Required fields: correlationId, routeId, target, status.");
                }

                RouteStatusEvent event = new RouteStatusEvent();
                event.setCorrelationId(correlationId);
                event.setRouteId(routeId);
                event.setTarget(target);
                event.setStatus(status.toUpperCase(Locale.ROOT));
                event.setDetails(details);
                event.setUpdatedAt(OffsetDateTime.now());
                producerTemplate.sendBody("seda:route-status", event);

                exchange.getMessage().setBody(Map.of(
                    "accepted", true,
                    "correlationId", correlationId,
                    "routeId", routeId
                ));
            })
            .setHeader(Exchange.HTTP_RESPONSE_CODE, constant(202))
            .marshal().json()
            .setHeader(Exchange.CONTENT_TYPE, constant("application/json"));

        from("direct:query-status")
            .routeId("status-query-route")
            .setHeader("correlation_id", header("correlationId"))
            .to("sql:{{status.select-sql}}?dataSource=#statusDataSource&outputType=SelectList")
            .choice()
                .when(simple("${body.size} == 0"))
                    .setHeader(Exchange.HTTP_RESPONSE_CODE, constant(404))
                    .setBody(simple("{\"error\":\"Not Found\",\"message\":\"No status found for correlationId ${header.correlation_id}\"}"))
                .otherwise()
                    .setHeader(Exchange.HTTP_RESPONSE_CODE, constant(200))
                    .marshal().json()
            .end()
            .setHeader(Exchange.CONTENT_TYPE, constant("application/json"));

        from("direct:query-status-summary")
            .routeId("status-summary-route")
            .setHeader("correlation_id", header("correlationId"))
            .to("sql:{{status.select-latest-sql}}?dataSource=#statusDataSource&outputType=SelectList")
            .process(exchange -> {
                @SuppressWarnings("unchecked")
                List<Map<String, Object>> rows = exchange.getMessage().getBody(List.class);
                if (rows == null || rows.isEmpty()) {
                    exchange.getMessage().setHeader(Exchange.HTTP_RESPONSE_CODE, 404);
                    exchange.getMessage().setBody(Map.of(
                        "error", "Not Found",
                        "message", "No status found for correlationId " + exchange.getMessage().getHeader("correlation_id", String.class)
                    ));
                    return;
                }

                Map<String, Object> summary = new LinkedHashMap<>();
                summary.put("correlationId", exchange.getMessage().getHeader("correlation_id", String.class));
                summary.put("latest", rows);
                exchange.getMessage().setHeader(Exchange.HTTP_RESPONSE_CODE, 200);
                exchange.getMessage().setBody(summary);
            })
            .marshal().json()
            .setHeader(Exchange.CONTENT_TYPE, constant("application/json"));
    }

    /**
     * Validates and normalizes target identifiers accepted by the public API.
     */
    private String normalizeTarget(String target) {
        String normalized = target.toLowerCase(Locale.ROOT);
        if (!"ocipi".equals(normalized) && !"d7i".equals(normalized) && !"ehurt".equals(normalized)) {
            throw new IllegalArgumentException("Unsupported target. Use one of: ocipi, d7i, ehurt.");
        }
        return normalized;
    }

    /**
     * Maps external target to downstream route id used for sync status lookups.
     */
    private String routeIdForTarget(String normalized) {
        return switch (normalized) {
            case "ocipi" -> "camel-route-1-ocipi";
            case "d7i" -> "camel-route-2-d7i";
            case "ehurt" -> "camel-route-3-ehurt";
            default -> throw new IllegalArgumentException("Unsupported target: " + normalized);
        };
    }

    /**
     * Safe string conversion helper for loosely typed request maps.
     */
    private String str(Object value) {
        return value == null ? null : String.valueOf(value);
    }
}
