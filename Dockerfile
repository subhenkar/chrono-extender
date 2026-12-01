# Base image: official python:3.12-slim multi-platform index digest verified from Docker Hub on 2026-12-01.
FROM python:3.12-slim@sha256:5b5fe805d367f8f5a359ded6ab2652b7f9a206453ee6ee789c0045ba6ec15016

ARG CHRONO_VERSION=1.0.0
ARG CHRONO_VCS_REF=unknown
ARG CHRONO_BUILD_DATE=unknown

LABEL org.opencontainers.image.title="Chrono Placement Webhook" \
      org.opencontainers.image.description="Kubernetes GPU-cluster scheduling extender" \
      org.opencontainers.image.version="${CHRONO_VERSION}" \
      org.opencontainers.image.revision="${CHRONO_VCS_REF}" \
      org.opencontainers.image.created="${CHRONO_BUILD_DATE}"

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /app

COPY --chown=10001:10001 app/ /app/

USER 10001:10001

EXPOSE 8888

ENTRYPOINT ["python", "/app/app.py"]
