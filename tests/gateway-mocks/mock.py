"""A mock backend for scripts/gateway-mocks.sh, run as every row and as Azure: it records each
request it gets (method, path, headers, and body) and answers each with the next status queued for
it, 200 once the queue is empty, a status of 0 closing the connection with no reply. Its control
paths, under /mock/, are the harness's: POST /mock/replies queues {"statuses": [...]} in place of
the queue, GET /mock/received lists the requests recorded, and POST /mock/reset clears both. Its
name, the first argument, marks each reply's body. See docs/gateway.md
"""

import json
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

NAME = sys.argv[1] if len(sys.argv) > 1 else "mock"
lock = threading.Lock()
queue = []
received = []


def reply_body(status, model):
    if status == 200:
        return {
            "id": f"{NAME}-reply",
            "object": "chat.completion",
            "created": 0,
            "model": model,
            "choices": [
                {
                    "index": 0,
                    "message": {"role": "assistant", "content": f"pong from {NAME}"},
                    "finish_reason": "stop",
                }
            ],
            "usage": {"prompt_tokens": 1, "completion_tokens": 1, "total_tokens": 2},
        }
    return {"error": {"message": f"{NAME} answered {status}", "type": "mock", "code": str(status)}}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def read_body(self):
        if self.headers.get("transfer-encoding", "").lower() == "chunked":
            chunks = []
            while True:
                size = int(self.rfile.readline().split(b";")[0].strip(), 16)
                if size == 0:
                    self.rfile.readline()
                    return b"".join(chunks)
                chunks.append(self.rfile.read(size))
                self.rfile.readline()
        return self.rfile.read(int(self.headers.get("content-length") or 0))

    def send_json(self, status, value):
        data = json.dumps(value).encode()
        self.send_response(status)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def control(self, raw):
        global queue
        with lock:
            if self.command == "POST" and self.path == "/mock/replies":
                queue = list(json.loads(raw)["statuses"])
                return self.send_json(200, {"queued": queue})
            if self.command == "GET" and self.path == "/mock/received":
                return self.send_json(200, received)
            if self.command == "POST" and self.path == "/mock/reset":
                queue = []
                received.clear()
                return self.send_json(200, {})
        return self.send_json(404, {"error": "no such control path"})

    def handle_any(self):
        raw = self.read_body()
        if self.path.startswith("/mock/"):
            return self.control(raw)
        try:
            body = json.loads(raw) if raw else None
        except ValueError:
            body = raw.decode(errors="replace")
        with lock:
            received.append(
                {
                    "method": self.command,
                    "path": self.path,
                    "headers": {k.lower(): v for k, v in self.headers.items()},
                    "body": body,
                }
            )
            status = queue.pop(0) if queue else 200
        if status == 0:
            self.close_connection = True
            return
        model = body.get("model", "") if isinstance(body, dict) else ""
        self.send_json(status, reply_body(status, model))

    do_GET = do_POST = do_PUT = do_DELETE = handle_any


ThreadingHTTPServer(("0.0.0.0", 8000), Handler).serve_forever()
