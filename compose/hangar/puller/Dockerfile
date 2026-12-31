FROM golang:alpine AS hangar-cli
RUN go install github.com/hangar-hub/hangar/cmd/hangar@latest

FROM python:3.12-alpine
RUN apk add --no-cache ca-certificates
COPY --from=hangar-cli /go/bin/hangar /usr/local/bin/hangar
RUN pip install --no-cache-dir PyYAML
WORKDIR /app
COPY pull-models.py /app/pull-models.py
ENTRYPOINT ["python", "/app/pull-models.py"]
