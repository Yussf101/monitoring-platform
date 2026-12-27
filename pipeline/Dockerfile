# Stage 1: Build virtual environment with pinned dependencies
FROM python:3.12.16-slim-trixie AS builder

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1

WORKDIR /build

RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Stage 2: Hardened non-root runtime
FROM python:3.12.16-slim-trixie AS runtime

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PATH="/opt/venv/bin:$PATH"

WORKDIR /app

RUN groupadd --gid 10001 --system appgroup \
    && useradd --uid 10001 --gid 10001 --system --no-create-home --shell /usr/sbin/nologin appuser

COPY --from=builder /opt/venv /opt/venv
COPY producer.py consumer.py ./

RUN chmod -R a+rX /app

USER 10001:10001

HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
    CMD ["python", "-c", "import os, pathlib, sys\nme = str(os.getpid())\nfor p in pathlib.Path('/proc').iterdir():\n    if not p.name.isdigit() or p.name == me:\n        continue\n    try:\n        args = (p / 'cmdline').read_text(encoding='utf-8', errors='ignore').split('\\0')\n        if not args or 'python' not in os.path.basename(args[0]):\n            continue\n        if not any(a in ('producer.py', 'consumer.py') or a.endswith(('/producer.py', '/consumer.py')) for a in args[1:]):\n            continue\n        status = (p / 'status').read_text(encoding='utf-8', errors='ignore')\n        if any(line.startswith('State:') and 'Z' not in line and 'X' not in line for line in status.splitlines()):\n            sys.exit(0)\n    except OSError:\n        continue\nsys.exit(1)"]

CMD ["python", "-u", "producer.py"]
