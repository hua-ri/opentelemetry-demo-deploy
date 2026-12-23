FROM m.daocloud.io/docker.io/library/eclipse-temurin:17-jre
WORKDIR /app
COPY target/java-demo-0.0.1-SNAPSHOT.jar /app/app.jar
COPY opentelemetry-javaagent.jar /opt/otel/opentelemetry-javaagent.jar
USER 1000:1000
EXPOSE 8080
ENTRYPOINT ["java", "-javaagent:/opt/otel/opentelemetry-javaagent.jar", "-jar", "/app/app.jar"]
