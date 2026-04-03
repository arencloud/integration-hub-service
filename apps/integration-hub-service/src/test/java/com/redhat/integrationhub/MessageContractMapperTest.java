package com.redhat.integrationhub;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.util.Map;

import com.redhat.integrationhub.model.CanonicalMessage;
import com.redhat.integrationhub.service.MessageContractMapper;
import org.junit.jupiter.api.Test;

class MessageContractMapperTest {

    private final MessageContractMapper mapper = new MessageContractMapper();

    @Test
    void canonicalMessageIsBuiltFromDispatchPayload() {
        String body = "{\"eventType\":\"ORDER_CREATED\",\"sourceSystem\":\"PORTAL\",\"payload\":{\"orderId\":\"1\"},\"metadata\":{\"region\":\"eu\"}}";

        CanonicalMessage msg = mapper.toCanonical(body, "corr-1", "ocipi");

        assertEquals("corr-1", msg.getCorrelationId());
        assertEquals("ORDER_CREATED", msg.getEventType());
        assertEquals("PORTAL", msg.getSourceSystem());
        assertEquals("1", msg.getPayload().get("orderId"));
        assertEquals("eu", msg.getMetadata().get("region"));
    }

    @Test
    void payloadFieldMustBeObject() {
        String invalid = "{\"eventType\":\"E\",\"payload\":\"bad\"}";
        assertThrows(IllegalArgumentException.class, () -> mapper.toCanonical(invalid, "corr-2", "d7i"));
    }

    @Test
    void soapEnvelopeUsesEscapedValues() {
        CanonicalMessage msg = new CanonicalMessage();
        msg.setCorrelationId("corr-xml");
        msg.setEventType("A&B");
        msg.setSourceSystem("SRC");
        msg.setPayload(Map.of("note", "<value>"));
        msg.setMetadata(Map.of());

        String template = "<root><id>{{correlationId}}</id><ev>{{eventType}}</ev><payload>{{payloadJsonEscaped}}</payload></root>";
        String xml = mapper.toD7iSoapEnvelope(msg, template);

        assertTrue(xml.contains("<id>corr-xml</id>"));
        assertTrue(xml.contains("<ev>A&amp;B</ev>"));
        assertTrue(xml.contains("&lt;value&gt;"));
    }
}
