package com.redhat.demo.ocipi;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import javax.sql.DataSource;

import jakarta.enterprise.context.ApplicationScoped;
import jakarta.inject.Inject;
import jakarta.ws.rs.GET;
import jakarta.ws.rs.Path;
import jakarta.ws.rs.PathParam;
import jakarta.ws.rs.Produces;
import jakarta.ws.rs.core.MediaType;

/**
 * Read-only OCIPI demo API for validating data persisted by the integration flow.
 */
@Path("/ocipi")
@ApplicationScoped
public class OcipiViewerResource {

    @Inject
    DataSource dataSource;

    @GET
    @Path("/events")
    @Produces(MediaType.APPLICATION_JSON)
    public List<Map<String, Object>> events() throws Exception {
        // Keep ordering deterministic for demos and troubleshooting.
        String sql = """
            SELECT message_id, event_type, source_system, payload_json, created_at
            FROM ocipi_events
            ORDER BY created_at DESC
            LIMIT 200
            """;

        try (Connection c = dataSource.getConnection();
             PreparedStatement ps = c.prepareStatement(sql);
             ResultSet rs = ps.executeQuery()) {
            List<Map<String, Object>> out = new ArrayList<>();
            while (rs.next()) {
                Map<String, Object> row = new LinkedHashMap<>();
                row.put("messageId", rs.getString("message_id"));
                row.put("eventType", rs.getString("event_type"));
                row.put("sourceSystem", rs.getString("source_system"));
                row.put("payloadJson", rs.getString("payload_json"));
                row.put("createdAt", rs.getObject("created_at"));
                out.add(row);
            }
            return out;
        }
    }

    @GET
    @Path("/events/{messageId}")
    @Produces(MediaType.APPLICATION_JSON)
    public List<Map<String, Object>> eventByMessageId(@PathParam("messageId") String messageId) throws Exception {
        // Lookup endpoint used during end-to-end correlation validation.
        String sql = """
            SELECT message_id, event_type, source_system, payload_json, created_at
            FROM ocipi_events
            WHERE message_id = ?
            ORDER BY created_at DESC
            """;

        try (Connection c = dataSource.getConnection();
             PreparedStatement ps = c.prepareStatement(sql)) {
            ps.setString(1, messageId);
            try (ResultSet rs = ps.executeQuery()) {
                List<Map<String, Object>> out = new ArrayList<>();
                while (rs.next()) {
                    Map<String, Object> row = new LinkedHashMap<>();
                    row.put("messageId", rs.getString("message_id"));
                    row.put("eventType", rs.getString("event_type"));
                    row.put("sourceSystem", rs.getString("source_system"));
                    row.put("payloadJson", rs.getString("payload_json"));
                    row.put("createdAt", rs.getObject("created_at"));
                    out.add(row);
                }
                return out;
            }
        }
    }
}
