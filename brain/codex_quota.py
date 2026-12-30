import json
import os
import selectors
import subprocess
import time
from pathlib import Path

CODEX = Path.home() / ".local/bin/codex"


def usage_percent():
    """Read the included Codex allowance without retrieving account details."""
    command = [
        str(CODEX),
        "app-server",
        "--listen",
        "stdio://",
        "--disable",
        "plugins",
        "--disable",
        "hooks",
    ]
    with (
        subprocess.Popen(
            command,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
        ) as process,
        selectors.DefaultSelector() as ready,
    ):
        try:

            def send(message):
                process.stdin.write(json.dumps(message).encode() + b"\n")
                process.stdin.flush()

            send(
                {
                    "id": 1,
                    "method": "initialize",
                    "params": {"clientInfo": {"name": "the-brain", "version": "1.0.0"}},
                }
            )
            ready.register(process.stdout, selectors.EVENT_READ)
            deadline = time.monotonic() + 12
            pending = b""
            while (remaining := deadline - time.monotonic()) > 0 and ready.select(
                remaining
            ):
                chunk = os.read(process.stdout.fileno(), 65536)
                if not chunk:
                    break
                *lines, pending = (pending + chunk).split(b"\n")
                for line in lines:
                    event = json.loads(line)
                    if event.get("id") == 1 and "result" in event:
                        send({"method": "initialized"})
                        send({"id": 2, "method": "account/rateLimits/read"})
                    if event.get("id") == 2:
                        result = event["result"]
                        limits = (result.get("rateLimitsByLimitId") or {}).get(
                            "codex"
                        ) or result["rateLimits"]
                        return tuple(
                            float(limits[key]["usedPercent"])
                            for key in ("primary", "secondary")
                        )
        finally:
            if process.poll() is None:
                process.terminate()
    raise TimeoutError("quota Codex indisponible")
