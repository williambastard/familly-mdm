FROM python:3.13-slim
WORKDIR /app
COPY server.py .
ENV FAMILLY_RELAY_HOST=0.0.0.0
USER 65534:65534
EXPOSE 8080
CMD ["python", "-IB", "server.py"]
