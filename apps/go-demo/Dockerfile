FROM m.daocloud.io/docker.io/library/alpine:3.21
RUN apk add --no-cache ca-certificates
COPY go-demo-linux /usr/local/bin/go-demo
USER 65532:65532
EXPOSE 8080
ENTRYPOINT ["/usr/local/bin/go-demo"]
