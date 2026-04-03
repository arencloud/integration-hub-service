FROM registry.redhat.io/ubi10/openjdk-25:latest

USER root
RUN mkdir -p /deployments && chown -R 185:0 /deployments

COPY --chown=185:0 target/quarkus-app/lib/ /deployments/lib/
COPY --chown=185:0 target/quarkus-app/*.jar /deployments/
COPY --chown=185:0 target/quarkus-app/app/ /deployments/app/
COPY --chown=185:0 target/quarkus-app/quarkus/ /deployments/quarkus/

USER 185
EXPOSE 8080
ENV JAVA_OPTIONS_APPEND="-Dquarkus.http.host=0.0.0.0"
ENTRYPOINT ["java", "-jar", "/deployments/quarkus-run.jar"]
