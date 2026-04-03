CREATE TABLE IF NOT EXISTS ocipi_events (
  id BIGSERIAL PRIMARY KEY,
  message_id VARCHAR(128) NOT NULL,
  event_type VARCHAR(128) NOT NULL,
  source_system VARCHAR(128) NOT NULL,
  payload_json TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_ocipi_message_id ON ocipi_events(message_id);

CREATE OR REPLACE FUNCTION process_ocipi(
    p_message_id VARCHAR,
    p_event_type VARCHAR,
    p_source_system VARCHAR,
    p_payload_json TEXT
) RETURNS VOID AS $$
BEGIN
    INSERT INTO ocipi_events(message_id, event_type, source_system, payload_json)
    VALUES (p_message_id, p_event_type, p_source_system, p_payload_json);
END;
$$ LANGUAGE plpgsql;
