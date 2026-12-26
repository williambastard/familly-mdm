FROM python:3.13-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt && install -d -o 65534 -g 65534 -m 700 /var/lib/sqlite /data
COPY server.py push.py families.py managed_play.py android_management.py apk_archive.py ./
ENV FAMILLY_RELAY_HOST=0.0.0.0
ENV FAMILLY_RELAY_DB=/var/lib/sqlite/push.sqlite3 FAMILLY_RELAY_REQUIRE_VOLUME=1
USER 65534:65534
EXPOSE 8080
CMD ["python", "-EBs", "server.py"]
