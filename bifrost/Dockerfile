FROM python:3.13-slim
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 PIP_DISABLE_PIP_VERSION_CHECK=1
WORKDIR /app
COPY requirements.txt .
RUN python -m pip install --no-cache-dir --only-binary=:all: -r requirements.txt && python -m pip check
COPY app.py bootstrap.py ./
USER 10001:10001
EXPOSE 8081
CMD ["uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8081", "--http", "h11", "--ws", "none", "--interface", "asgi3", "--workers", "1", "--limit-concurrency", "48", "--timeout-keep-alive", "5", "--timeout-graceful-shutdown", "15", "--no-access-log", "--no-proxy-headers", "--no-server-header"]
