CREATE TABLE IF NOT EXISTS route_status (
  id BIGSERIAL PRIMARY KEY,
  correlation_id VARCHAR(128) NOT NULL,
  route_id VARCHAR(128) NOT NULL,
  target_system VARCHAR(64) NOT NULL,
  status VARCHAR(32) NOT NULL,
  details TEXT,
  updated_at TIMESTAMPTZ NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_route_status_correlation_id ON route_status(correlation_id);
CREATE UNIQUE INDEX IF NOT EXISTS uq_route_status_correlation_route ON route_status(correlation_id, route_id);
