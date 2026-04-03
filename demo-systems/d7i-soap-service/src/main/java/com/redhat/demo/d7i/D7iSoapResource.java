package com.redhat.demo.d7i;

import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.Base64;
import java.util.Deque;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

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
 * D7I demo SOAP endpoint with basic-auth validation.
 *
 * <p>Used by Camel route #2 to demonstrate SOAP integration behavior.
 */
@Path("/soap/d7i")
@ApplicationScoped
public class D7iSoapResource {

    private static final Pattern CORRELATION_ID_PATTERN = Pattern.compile("<d7i:correlationId>(.*?)</d7i:correlationId>");
    private final Deque<Map<String, String>> lastRequests = new ArrayDeque<>();

    @ConfigProperty(name = "d7i.basic.user")
    String expectedUser;

    @ConfigProperty(name = "d7i.basic.pass")
    String expectedPass;

    @GET
    @Produces(MediaType.TEXT_XML)
    public String wsdl() {
        return """
            <definitions xmlns=\"http://schemas.xmlsoap.org/wsdl/\" targetNamespace=\"http://example.d7i/\">
              <documentation>Use GET /soap/d7i/wsdl for full document.</documentation>
            </definitions>
            """;
    }

    @GET
    @Path("/wsdl")
    @Produces(MediaType.TEXT_XML)
    public String fullWsdl() {
        return D7iWsdlHolder.WSDL;
    }

    @POST
    @Consumes(MediaType.TEXT_XML)
    @Produces(MediaType.TEXT_XML)
    public String submit(@HeaderParam("Authorization") String authorization, String body) {
        assertBasicAuth(authorization);

        String correlationId = extractCorrelationId(body);
        if (correlationId == null || correlationId.isBlank()) {
            correlationId = "unknown-correlation";
        }

        // Store only the latest sample payloads to keep memory usage bounded.
        lastRequests.addFirst(Map.of("correlationId", correlationId, "payload", body));
        while (lastRequests.size() > 20) {
            lastRequests.removeLast();
        }

        return """
            <soapenv:Envelope xmlns:soapenv=\"http://schemas.xmlsoap.org/soap/envelope/\" xmlns:d7i=\"http://example.d7i/\">
              <soapenv:Body>
                <d7i:submitResponse>
                  <d7i:correlationId>%s</d7i:correlationId>
                  <d7i:status>SUCCESS</d7i:status>
                </d7i:submitResponse>
              </soapenv:Body>
            </soapenv:Envelope>
            """.formatted(xmlEscape(correlationId));
    }

    @GET
    @Path("/received")
    @Produces(MediaType.APPLICATION_JSON)
    public Deque<Map<String, String>> received() {
        return lastRequests;
    }

    private void assertBasicAuth(String header) {
        // Validate credentials exactly as configured for deterministic demo behavior.
        if (header == null || !header.startsWith("Basic ")) {
            throw new IllegalArgumentException("Missing Basic Authorization header.");
        }
        String base64 = header.substring("Basic ".length()).trim();
        String decoded = new String(Base64.getDecoder().decode(base64), StandardCharsets.UTF_8);
        String[] parts = decoded.split(":", 2);
        String user = parts.length > 0 ? parts[0] : "";
        String pass = parts.length > 1 ? parts[1] : "";
        if (!expectedUser.equals(user) || !expectedPass.equals(pass)) {
            throw new IllegalArgumentException("Invalid D7I basic credentials.");
        }
    }

    /**
     * Extracts correlation id from the D7I SOAP body.
     */
    private String extractCorrelationId(String xml) {
        Matcher matcher = CORRELATION_ID_PATTERN.matcher(xml);
        return matcher.find() ? matcher.group(1) : null;
    }

    /**
     * Escapes XML-sensitive characters before embedding dynamic values in SOAP response.
     */
    private String xmlEscape(String value) {
        return value
            .replace("&", "&amp;")
            .replace("<", "&lt;")
            .replace(">", "&gt;")
            .replace("\"", "&quot;")
            .replace("'", "&apos;");
    }
}
