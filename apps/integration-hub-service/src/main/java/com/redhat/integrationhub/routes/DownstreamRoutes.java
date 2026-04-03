package com.redhat.integrationhub.routes;

import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.time.OffsetDateTime;
import java.util.Base64;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.redhat.integrationhub.model.CanonicalMessage;
import com.redhat.integrationhub.model.RouteStatusEvent;
import com.redhat.integrationhub.service.MessageContractMapper;
import jakarta.enterprise.context.ApplicationScoped;
import jakarta.inject.Inject;
import org.apache.camel.Exchange;
import org.apache.camel.ProducerTemplate;
import org.apache.camel.builder.RouteBuilder;
import org.apache.camel.http.base.HttpOperationFailedException;

/**
 * Downstream integration routes for OCIPI, D7I and EHURT.
 *
 * <p>This class implements the design's processing steps from target-specific transformation
 * through outbound delivery and route status emission.
 */
@ApplicationScoped
public class DownstreamRoutes extends RouteBuilder {

    private final ObjectMapper mapper = new ObjectMapper();

    @Inject
    ProducerTemplate producerTemplate;
    @Inject
    MessageContractMapper contractMapper;

    @Override
    public void configure() {
        // Unified dead-letter handling for any downstream processing failure.
        onException(Exception.class)
            .maximumRedeliveries("{{integration.max-redeliveries}}")
            .redeliveryDelay("{{integration.redelivery-delay-ms}}")
            .handled(true)
            .process(exchange -> {
                Exception ex = exchange.getProperty(Exchange.EXCEPTION_CAUGHT, Exception.class);
                String route = exchange.getFromRouteId();
                emitStatus(exchange, route, "FAILED", ex == null ? "Unknown error" : ex.getMessage());
            })
            .setHeader("kafka.KEY", header("correlationId"))
            .setBody(simple("${body}"))
            .to("kafka:{{kafka.topic.deadletter}}?brokers={{kafka.bootstrap-servers}}");

        // Step 2: Route #1 -> OCIPI (JDBC procedure)
        from("direct:route-1")
            .routeId("camel-route-1-ocipi")
            .process(exchange -> {
                CanonicalMessage canonical = contractMapper.toCanonical(
                    exchange.getMessage().getBody(String.class),
                    exchange.getMessage().getHeader("correlationId", String.class),
                    "ocipi"
                );
                exchange.getMessage().setHeader("message_id", canonical.getCorrelationId());
                exchange.getMessage().setHeader("event_type", canonical.getEventType());
                exchange.getMessage().setHeader("source_system", canonical.getSourceSystem());
                exchange.getMessage().setHeader("payload_json", contractMapper.toJson(canonical.getPayload()));
                exchange.getMessage().setBody(contractMapper.toJson(canonical));
            })
            .to("sql:{{ocipi.procedure-call}}?dataSource=#ocipiDataSource")
            .process(exchange -> emitStatus(exchange, "camel-route-1-ocipi", "SUCCESS", "OCIPI procedure executed"));

        // Step 3: Route #2 -> D7I (SOAP + Basic Auth)
        from("direct:route-2")
            .routeId("camel-route-2-d7i")
            .process(exchange -> {
                CanonicalMessage canonical = contractMapper.toCanonical(
                    exchange.getMessage().getBody(String.class),
                    exchange.getMessage().getHeader("correlationId", String.class),
                    "d7i"
                );
                String user = exchange.getContext().resolvePropertyPlaceholders("{{d7i.basic.username}}");
                String pass = exchange.getContext().resolvePropertyPlaceholders("{{d7i.basic.password}}");
                String template = exchange.getContext().resolvePropertyPlaceholders("{{d7i.soap.template}}");
                String basic = Base64.getEncoder().encodeToString((user + ":" + pass).getBytes(StandardCharsets.UTF_8));
                exchange.getMessage().setHeader("Authorization", "Basic " + basic);
                exchange.getMessage().setBody(contractMapper.toD7iSoapEnvelope(canonical, template));
            })
            .setHeader(Exchange.CONTENT_TYPE, constant("text/xml; charset=UTF-8"))
            .toD("{{d7i.soap.url}}?bridgeEndpoint=true&httpMethod=POST")
            .process(exchange -> emitStatus(exchange, "camel-route-2-d7i", "SUCCESS", "D7I SOAP call completed"));

        // Step 4 + 5: Route #3 -> OAuth request + EHURT REST
        from("direct:route-3")
            .routeId("camel-route-3-ehurt")
            .process(exchange -> {
                String correlationId = exchange.getMessage().getHeader("correlationId", String.class);
                CanonicalMessage canonical = contractMapper.toCanonical(
                    exchange.getMessage().getBody(String.class),
                    correlationId,
                    "ehurt"
                );
                exchange.setProperty("correlationId", correlationId);
                exchange.setProperty("ehurtRequestPayload", contractMapper.toEhurtRequest(canonical));
            })
            .removeHeaders("*")
            .setHeader("correlationId", exchangeProperty("correlationId"))
            .to("direct:get-ehurt-token")
            .removeHeaders("*")
            .setHeader("correlationId", exchangeProperty("correlationId"))
            .setHeader("Authorization", simple("Bearer ${exchangeProperty.ehurtAccessToken}"))
            .setHeader(Exchange.CONTENT_TYPE, constant("application/json"))
            .setBody(exchangeProperty("ehurtRequestPayload"))
            .marshal().json()
            .toD("{{ehurt.rest.url}}?httpMethod=POST")
            .process(exchange -> emitStatus(exchange, "camel-route-3-ehurt", "SUCCESS", "EHURT REST call completed"));

        from("direct:get-ehurt-token")
            .routeId("ehurt-token-route")
            .removeHeaders("*")
            .setHeader("correlationId", exchangeProperty("correlationId"))
            .process(exchange -> {
                String clientId = exchange.getContext().resolvePropertyPlaceholders("{{ehurt.oauth.client-id}}");
                String clientSecret = exchange.getContext().resolvePropertyPlaceholders("{{ehurt.oauth.client-secret}}");
                String grantType = exchange.getContext().resolvePropertyPlaceholders("{{ehurt.oauth.grant-type}}");
                String form = "grant_type=" + encode(grantType)
                    + "&client_id=" + encode(clientId)
                    + "&client_secret=" + encode(clientSecret);
                exchange.getMessage().setBody(form);
                exchange.getMessage().setHeader(Exchange.CONTENT_TYPE, "application/x-www-form-urlencoded");
            })
            .toD("{{ehurt.oauth.token-url}}?httpMethod=POST")
            .process(exchange -> {
                String body = exchange.getMessage().getBody(String.class);
                JsonNode node = mapper.readTree(body);
                String accessToken = node.path("access_token").asText();
                if (accessToken == null || accessToken.isBlank()) {
                    throw new HttpOperationFailedException("token-endpoint", 500, "Missing access_token", null, null, body);
                }
                exchange.setProperty("ehurtAccessToken", accessToken);
            });
    }

    /**
     * Emits normalized route status events to the internal status queue.
     */
    private void emitStatus(Exchange exchange, String routeId, String status, String details) {
        RouteStatusEvent event = new RouteStatusEvent();
        event.setCorrelationId(exchange.getMessage().getHeader("correlationId", String.class));
        event.setRouteId(routeId);
        event.setTarget(resolveTarget(routeId));
        event.setStatus(status);
        event.setDetails(details);
        event.setUpdatedAt(OffsetDateTime.now());

        producerTemplate.sendBody("seda:route-status", event);
    }

    /**
     * Resolves canonical target name based on internal route id.
     */
    private String resolveTarget(String routeId) {
        if ("camel-route-1-ocipi".equals(routeId)) {
            return "OCIPI";
        }
        if ("camel-route-2-d7i".equals(routeId)) {
            return "D7I";
        }
        if ("camel-route-3-ehurt".equals(routeId)) {
            return "EHURT";
        }
        return "UNKNOWN";
    }

    /**
     * URL-encodes OAuth form values.
     */
    private String encode(String value) {
        return URLEncoder.encode(value, StandardCharsets.UTF_8);
    }
}
