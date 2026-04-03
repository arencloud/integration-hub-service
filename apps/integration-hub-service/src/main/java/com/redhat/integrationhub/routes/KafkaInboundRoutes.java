package com.redhat.integrationhub.routes;

import org.apache.camel.builder.RouteBuilder;
import jakarta.enterprise.context.ApplicationScoped;

/**
 * Inbound Kafka fan-in for the integration hub.
 *
 * <p>Each consumer reads a dedicated topic, normalizes correlation metadata, and forwards
 * the exchange to the matching downstream Camel route.
 */
@ApplicationScoped
public class KafkaInboundRoutes extends RouteBuilder {

    @Override
    public void configure() {
        // Consumer #1 feeds the OCIPI processing route.
        from("kafka:{{kafka.topic.consumer1}}?brokers={{kafka.bootstrap-servers}}&groupId={{kafka.group.consumer1}}&autoOffsetReset=earliest")
            .routeId("kafka-consumer-1")
            .setHeader("correlationId", simple("${header[kafka.KEY]}"))
            .choice()
                .when(simple("${header.correlationId} == null || ${header.correlationId} == ''"))
                    .setHeader("correlationId", simple("${exchangeId}"))
            .end()
            .to("direct:route-1");

        // Consumer #2 feeds the D7I SOAP processing route.
        from("kafka:{{kafka.topic.consumer2}}?brokers={{kafka.bootstrap-servers}}&groupId={{kafka.group.consumer2}}&autoOffsetReset=earliest")
            .routeId("kafka-consumer-2")
            .setHeader("correlationId", simple("${header[kafka.KEY]}"))
            .choice()
                .when(simple("${header.correlationId} == null || ${header.correlationId} == ''"))
                    .setHeader("correlationId", simple("${exchangeId}"))
            .end()
            .to("direct:route-2");

        // Consumer #3 feeds the EHURT REST processing route.
        from("kafka:{{kafka.topic.consumer3}}?brokers={{kafka.bootstrap-servers}}&groupId={{kafka.group.consumer3}}&autoOffsetReset=earliest")
            .routeId("kafka-consumer-3")
            .setHeader("correlationId", simple("${header[kafka.KEY]}"))
            .choice()
                .when(simple("${header.correlationId} == null || ${header.correlationId} == ''"))
                    .setHeader("correlationId", simple("${exchangeId}"))
            .end()
            .to("direct:route-3");
    }
}
