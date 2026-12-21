FROM python:3.12-slim
LABEL org.opencontainers.image.source="https://github.com/bormaxi8080/fcc-model-check"
RUN apt-get update && apt-get install -y --no-install-recommends bash ca-certificates curl jq \
    && rm -rf /var/lib/apt/lists/* && pip install --no-cache-dir python-dotenv==1.2.1
ENV HOME=/home/fcc
RUN useradd --create-home fcc
COPY --chmod=755 fcc-model-check.sh /usr/local/bin/fcc-model-check
USER fcc
ENTRYPOINT ["/usr/local/bin/fcc-model-check"]
CMD ["--help"]
