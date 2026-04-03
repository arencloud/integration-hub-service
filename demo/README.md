# End-to-End Demo Systems

This folder adds demo target systems for your design:

- `D7I SOAP/WSDL` app (Basic Auth): `demo-systems/d7i-soap-service`
- `EHURT REST` app (Bearer token): `demo-systems/ehurt-service`
- `OCIPI DB procedure` + viewer app:
  - DB schema/function: `demo-systems/ocipi-db/sql/01_ocipi_schema.sql`
  - Viewer API: `demo-systems/ocipi-service`

## 1. Start demo databases

```bash
cd demo
docker compose up -d
```

`ocipi-db` is exposed at `localhost:5432`, `status-db` is exposed at `localhost:5433`.

## 2. Run target apps

Open 3 terminals:

```bash
cd demo-systems/d7i-soap-service
export ARENCLOUD_MAVEN_USERNAME=<repo-user>
export ARENCLOUD_MAVEN_PASSWORD=<repo-password>
mvn quarkus:dev
```

```bash
cd demo-systems/ehurt-service
export ARENCLOUD_MAVEN_USERNAME=<repo-user>
export ARENCLOUD_MAVEN_PASSWORD=<repo-password>
mvn quarkus:dev
```

```bash
cd demo-systems/ocipi-service
export ARENCLOUD_MAVEN_USERNAME=<repo-user>
export ARENCLOUD_MAVEN_PASSWORD=<repo-password>
export OCIPI_DB_URL=jdbc:postgresql://localhost:5432/ocipi
export OCIPI_DB_USER=ocipi
export OCIPI_DB_PASS=ocipi
mvn quarkus:dev
```

## 3. Run integration hub

In another terminal:

```bash
cd apps/integration-hub-service
export STATUS_DB_URL=jdbc:postgresql://localhost:5433/status
export STATUS_DB_USER=status
export STATUS_DB_PASS=status
export OCIPI_DB_URL=jdbc:postgresql://localhost:5432/ocipi
export OCIPI_DB_USER=ocipi
export OCIPI_DB_PASS=ocipi

# use your deployed Kafka + Keycloak values
export KAFKA_BOOTSTRAP_SERVERS=<your-kafka-bootstrap>
export KEYCLOAK_URL=<your-keycloak-realm-url>
export KEYCLOAK_CLIENT_ID=<your-client-id>
export KEYCLOAK_CLIENT_SECRET=<your-client-secret>
export ARENCLOUD_MAVEN_USERNAME=<repo-user>
export ARENCLOUD_MAVEN_PASSWORD=<repo-password>

mvn quarkus:dev
```

## 3a. One-command mode (recommended)

If you want all apps started together:

```bash
export KAFKA_BOOTSTRAP_SERVERS=<your-kafka-bootstrap>
export KEYCLOAK_URL=<your-keycloak-realm-url>
export KEYCLOAK_CLIENT_ID=<your-client-id>
export KEYCLOAK_CLIENT_SECRET=<your-client-secret>
export ARENCLOUD_MAVEN_USERNAME=<repo-user>
export ARENCLOUD_MAVEN_PASSWORD=<repo-password>
./demo/run-all.sh
```

Stop everything:

```bash
./demo/stop-all.sh
```

Logs are written to `demo/.run/logs/`.

## 4. End-to-end checks

### D7I WSDL

```bash
curl http://localhost:8082/soap/d7i/wsdl
```

### Dispatch a message

```bash
curl -X POST \
  "http://localhost:8080/api/integration/dispatch/d7i" \
  -H "Authorization: Bearer <jwt>" \
  -H "Content-Type: application/json" \
  -H "X-Correlation-Id: demo-corr-001" \
  -d '{"eventType":"ORDER_CREATED","sourceSystem":"CLIENT_PORTAL","payload":{"orderId":"123","amount":99.5},"metadata":{"region":"eu"}}'
```

### Verify D7I received SOAP

```bash
curl http://localhost:8082/soap/d7i/received
```

### Verify OCIPI DB inserts

```bash
curl http://localhost:8084/ocipi/events
```
