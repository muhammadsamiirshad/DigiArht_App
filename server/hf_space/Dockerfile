# DigiArht API server on a Hugging Face Docker Space.
# The Space runs the container as user 1000 and sends traffic to port 7860 (app_port in README.md).
FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 PIP_NO_CACHE_DIR=1 \
    DB_MODE=rest MODELS_DIR=/home/user/app/models HF_HUB_DISABLE_TELEMETRY=1
RUN apt-get update && apt-get install -y --no-install-recommends libgl1 libglib2.0-0 \
    && rm -rf /var/lib/apt/lists/*
RUN useradd -m -u 1000 user
USER user
WORKDIR /home/user/app
COPY --chown=user requirements.txt .
RUN pip install --user -r requirements.txt
COPY --chown=user app ./app
COPY --chown=user models ./models
EXPOSE 7860
# One worker: the five models are loaded once (about 0.5 GB of RAM) and both CPU cores are used per photo.
CMD ["python", "-m", "uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "7860", "--workers", "1", "--proxy-headers"]
