FROM python:3.12-slim
RUN apt-get update \
    && apt-get install -y --no-install-recommends openssh-client iputils-ping \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /app
ENV PYTHONDONTWRITEBYTECODE=1
COPY relay.py settings.py maclink.py /app/
USER 65534:65534
CMD ["python", "-u", "/app/relay.py"]
