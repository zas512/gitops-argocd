FROM python:3.12-alpine
RUN apk add --no-cache git
WORKDIR /app
COPY server.py .
USER 65534:65534
EXPOSE 8080
CMD ["python", "server.py", "--repositories", "/repos", "--bind", "0.0.0.0"]
