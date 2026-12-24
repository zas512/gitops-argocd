from pathlib import Path
import os
import subprocess
import sys
import tempfile
from threading import Thread
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "repo-server"))
from server import make_server, verify_backend


def git(path, *args):
    return subprocess.check_output(["git", "-C", str(path), *args], stderr=subprocess.PIPE, text=True).strip()


class GitTransportTest(unittest.TestCase):
    def test_preflight_rejects_missing_cgi_executable(self):
        with tempfile.TemporaryDirectory() as tmp:
            # Git's real executable lookup now points at an empty directory.
            with patch.dict(os.environ, {"GIT_EXEC_PATH": tmp}):
                with self.assertRaisesRegex(RuntimeError, "Git CGI preflight failed"):
                    verify_backend(Path(tmp))

    def test_clone_and_follow_new_commit(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            repos = root / "repos"
            repos.mkdir()
            bare = repos / "demo.git"
            subprocess.run(["git", "init", "-q", "--bare", "-b", "main", str(bare)], check=True)
            working = root / "working"
            working.mkdir()
            git(working, "init", "-q", "-b", "main")
            git(working, "config", "user.email", "lab@example.invalid")
            git(working, "config", "user.name", "Lab")
            demo = working / "hello"
            demo.write_text("one")
            git(working, "add", "hello")
            git(working, "commit", "-qm", "Initial")
            git(working, "push", str(bare), "main")

            with make_server(("127.0.0.1", 0), repos) as server:
                thread = Thread(target=server.serve_forever, daemon=True)
                thread.start()
                try:
                    endpoint = f"http://127.0.0.1:{server.server_port}/demo.git"
                    git(root, "clone", "-q", endpoint, "clone")
                    clone = root / "clone"
                    self.assertEqual((clone / "hello").read_text(), "one")
                    demo.write_text("two")
                    git(working, "commit", "-qam", "Update")
                    git(working, "push", str(bare), "main")
                    git(clone, "pull", "--ff-only")
                    self.assertEqual((clone / "hello").read_text(), "two")
                    with self.assertRaises(subprocess.CalledProcessError):
                        git(working, "push", endpoint, "main")
                finally:
                    server.shutdown()
                    thread.join()
