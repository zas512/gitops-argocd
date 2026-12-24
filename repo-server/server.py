"""Read-only smart HTTP Git endpoint for the isolated kind lab."""

import argparse
import os
import subprocess
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

MAX_REQUEST = 4 * 1024 * 1024


def backend_command(repo):
    # The lab mounts this one known bare repository read-only under another UID.
    return ["git", "-c", f"safe.directory={repo}", "-c", "http.receivepack=false", "http-backend"]


def backend_error(result):
    # This backend serves only local, synthetic Git data; don't print request
    # headers, body or process environment. Bound the diagnostic to stderr.
    return result.stderr.decode("utf-8", errors="replace").strip()[:1500] or "(no stderr)"


def verify_backend(repositories):
    """Fail startup if the actual CGI backend cannot advertise the seeded branch."""
    env = {
        **os.environ,
        "GIT_PROJECT_ROOT": str(repositories),
        "GIT_HTTP_EXPORT_ALL": "1",
        "REQUEST_METHOD": "GET",
        "PATH_INFO": "/demo.git/info/refs",
        "QUERY_STRING": "service=git-upload-pack",
        "CONTENT_LENGTH": "0",
        "CONTENT_TYPE": "",
        "REMOTE_ADDR": "127.0.0.1",
    }
    env.pop("HTTP_GIT_PROTOCOL", None)
    result = subprocess.run(backend_command(repositories / "demo.git"),
                            input=b"", stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            env=env, timeout=15)
    if (result.returncode != 0
            or b"application/x-git-upload-pack-advertisement" not in result.stdout
            or b"refs/heads/main" not in result.stdout):
        raise RuntimeError(f"Git CGI preflight failed (exit {result.returncode}): {backend_error(result)}")


class GitHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        self.serve_git()

    def do_POST(self):
        self.serve_git()

    def serve_git(self):
        target = urlsplit(self.path)
        allowed = (
            self.command == "GET" and target.path == "/demo.git/info/refs"
            and target.query == "service=git-upload-pack"
        ) or (
            self.command == "POST" and target.path == "/demo.git/git-upload-pack"
            and not target.query
        )
        if not allowed:
            self.send_error(404)
            return
        try:
            size = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            self.send_error(400)
            return
        if not 0 <= size <= MAX_REQUEST:
            self.send_error(413)
            return
        data = self.rfile.read(size)
        env = {
            **os.environ,
            "GIT_PROJECT_ROOT": str(self.server.repositories),
            "GIT_HTTP_EXPORT_ALL": "1",
            "REQUEST_METHOD": self.command,
            "PATH_INFO": target.path,
            "QUERY_STRING": target.query,
            "CONTENT_TYPE": self.headers.get("Content-Type", ""),
            "CONTENT_LENGTH": str(size),
            "REMOTE_ADDR": self.client_address[0],
        }
        if self.headers.get("Git-Protocol"):
            env["HTTP_GIT_PROTOCOL"] = self.headers["Git-Protocol"]
        repo = self.server.repositories / "demo.git"
        cmd = backend_command(repo)
        try:
            result = subprocess.run(cmd, input=data, stdout=subprocess.PIPE,
                                    stderr=subprocess.PIPE, env=env, timeout=60)
        except subprocess.TimeoutExpired:
            self.send_error(504)
            return
        if result.returncode != 0:
            self.log_error("Git backend exit %d: %s", result.returncode, backend_error(result))
            self.send_error(502, "Git backend failed")
            return
        raw_header, sep, body = result.stdout.partition(b"\r\n\r\n")
        if not sep:
            raw_header, sep, body = result.stdout.partition(b"\n\n")
        if not sep:
            self.log_error("Git backend emitted no CGI headers: %s", backend_error(result))
            self.send_error(502, "Invalid Git backend response")
            return
        headers = []
        status = 200
        for line in raw_header.decode("latin-1").splitlines():
            name, _, value = line.partition(":")
            if name.lower() == "status":
                status = int(value.strip().split()[0])
            elif name.lower() not in {"content-length", "transfer-encoding", "connection"}:
                headers.append((name, value.strip()))
        self.send_response(status)
        for name, value in headers:
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def make_server(address, repositories):
    repositories = Path(repositories).resolve()
    verify_backend(repositories)
    server = ThreadingHTTPServer(address, GitHandler)
    server.repositories = repositories
    return server


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repositories", required=True)
    parser.add_argument("--bind", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8080)
    args = parser.parse_args()
    with make_server((args.bind, args.port), args.repositories) as server:
        server.serve_forever()
