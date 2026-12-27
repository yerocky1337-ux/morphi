FROM python:3.12-slim
WORKDIR /app
COPY gateway.py mini_auth.py shared_shopping.py /app/
COPY miniapp /app/miniapp/
COPY shopping /app/shopping/
RUN install -d -m 0700 -o 65534 -g 65534 /var/lib/nora
USER 65534:65534
CMD ["python", "-u", "/app/gateway.py"]
