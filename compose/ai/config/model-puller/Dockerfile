FROM ollama/ollama:latest

USER root

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
    python3 python3-pip curl ca-certificates tar \
    && rm -rf /var/lib/apt/lists/*

ARG HANGAR_VERSION
ARG TARGETARCH=amd64

RUN curl -fsSLO \
    "https://github.com/hangar-hub/hangar/releases/download/v${HANGAR_VERSION}/checksums.txt" \
    && curl -fsSLO \
    "https://github.com/hangar-hub/hangar/releases/download/v${HANGAR_VERSION}/hangar_${HANGAR_VERSION}_linux_${TARGETARCH}.tar.gz" \
    && sha256sum --ignore-missing -c checksums.txt \
    && tar -xzf "hangar_${HANGAR_VERSION}_linux_${TARGETARCH}.tar.gz" hangar \
    && install -m 0755 hangar /usr/local/bin/hangar \
    && rm -f hangar checksums.txt *.tar.gz

RUN python3 -m pip install --no-cache-dir --break-system-packages PyYAML

WORKDIR /app
COPY scripts/model_puller.py /app/model_puller.py

ENTRYPOINT ["python3", "/app/model_puller.py"]
