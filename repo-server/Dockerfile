FROM python:3.12-alpine
# Alpine packages the smart HTTP CGI executable separately from the Git client.
RUN apk add --no-cache git git-daemon \
    && test -x "$(git --exec-path)/git-http-backend"
WORKDIR /app
COPY server.py .
USER 65534:65534
EXPOSE 8080
CMD ["python", "server.py", "--repositories", "/repos", "--bind", "0.0.0.0"]
