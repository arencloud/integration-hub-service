package com.redhat.integrationhub.service;

import java.time.OffsetDateTime;
import java.util.LinkedHashMap;
import java.util.Map;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.core.type.TypeReference;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.redhat.integrationhub.model.CanonicalMessage;
import jakarta.enterprise.context.ApplicationScoped;
import jakarta.inject.Inject;

/**
 * Central contract mapping utility for the integration hub.
 *
 * <p>Transforms external JSON payloads into canonical messages and adapts canonical
 * content for downstream protocol-specific formats.
 */
@ApplicationScoped
public class MessageContractMapper {

    private final ObjectMapper mapper;

    public MessageContractMapper() {
        this(new ObjectMapper().findAndRegisterModules());
    }

    @Inject
    MessageContractMapper(ObjectMapper mapper) {
        this.mapper = mapper;
    }

    /**
     * Parses and validates incoming API payload into canonical envelope.
     */
    public CanonicalMessage toCanonical(String body, String correlationId, String target) {
        Map<String, Object> input;
        try {
            input = mapper.readValue(body, new TypeReference<>() {});
        } catch (Exception e) {
            throw new IllegalArgumentException("Request body must be valid JSON object.", e);
        }

        Object payloadObj = input.get("payload");
        if (!(payloadObj instanceof Map<?, ?>)) {
            throw new IllegalArgumentException("Required JSON field 'payload' must be an object.");
        }

        CanonicalMessage message = new CanonicalMessage();
        message.setCorrelationId(correlationId);
        message.setTarget(target);
        message.setEventType(strOrDefault(input.get("eventType"), "UNKNOWN_EVENT"));
        message.setSourceSystem(strOrDefault(input.get("sourceSystem"), "UNKNOWN_SOURCE"));
        @SuppressWarnings("unchecked")
        Map<String, Object> payload = (Map<String, Object>) payloadObj;
        message.setPayload(payload);

        Object metadataObj = input.get("metadata");
        if (metadataObj instanceof Map<?, ?>) {
            @SuppressWarnings("unchecked")
            Map<String, Object> metadata = (Map<String, Object>) metadataObj;
            message.setMetadata(metadata);
        } else {
            message.setMetadata(new LinkedHashMap<>());
        }

        message.setReceivedAt(OffsetDateTime.now());
        return message;
    }

    /**
     * Serializes arbitrary payload to JSON string.
     */
    public String toJson(Object value) {
        try {
            return mapper.writeValueAsString(value);
        } catch (JsonProcessingException e) {
            throw new IllegalArgumentException("Unable to serialize JSON payload.", e);
        }
    }

    /**
     * Renders a SOAP envelope by replacing pre-defined template placeholders.
     */
    public String toD7iSoapEnvelope(CanonicalMessage message, String template) {
        String payloadJson = toJson(message.getPayload());
        String metadataJson = toJson(message.getMetadata());

        return template
            .replace("{{correlationId}}", xmlEscape(message.getCorrelationId()))
            .replace("{{eventType}}", xmlEscape(message.getEventType()))
            .replace("{{sourceSystem}}", xmlEscape(message.getSourceSystem()))
            .replace("{{payloadJsonEscaped}}", xmlEscape(payloadJson))
            .replace("{{metadataJsonEscaped}}", xmlEscape(metadataJson));
    }

    /**
     * Builds EHURT REST request contract from canonical envelope.
     */
    public Map<String, Object> toEhurtRequest(CanonicalMessage message) {
        Map<String, Object> request = new LinkedHashMap<>();
        request.put("correlationId", message.getCorrelationId());
        request.put("eventType", message.getEventType());
        request.put("sourceSystem", message.getSourceSystem());
        request.put("target", message.getTarget());
        request.put("payload", message.getPayload());
        request.put("metadata", message.getMetadata());
        request.put("receivedAt", message.getReceivedAt().toString());
        return request;
    }

    /**
     * Escapes reserved XML characters for safe embedding into XML elements.
     */
    public String xmlEscape(String value) {
        if (value == null) {
            return "";
        }
        return value
            .replace("&", "&amp;")
            .replace("<", "&lt;")
            .replace(">", "&gt;")
            .replace("\"", "&quot;")
            .replace("'", "&apos;");
    }

    /**
     * Reads value as string and applies fallback when empty.
     */
    private String strOrDefault(Object value, String defaultValue) {
        if (value == null) {
            return defaultValue;
        }
        String out = String.valueOf(value);
        return out.isBlank() ? defaultValue : out;
    }
}
