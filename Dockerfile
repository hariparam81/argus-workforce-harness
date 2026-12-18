FROM python:3.12-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY service.py eligibility.py harness.py ./
USER 65532
CMD ["gunicorn","--bind=0.0.0.0:8080","--threads=4","service:app"]
