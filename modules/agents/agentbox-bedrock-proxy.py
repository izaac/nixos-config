"""agentbox Bedrock SigV4 signing proxy (host side, ninja only).

The agentbox guest sends Bedrock Converse requests here with dummy
SigV4 credentials (see agentbox-guest.nix). This proxy strips the
guest's Authorization, Host, X-Amz-* and hop-by-hop headers, re-signs
each request with fresh host credentials (AWS profile "bedrock",
loaded per request so a host `aws sso login --profile bedrock`
refresh is picked up immediately), and streams the real Bedrock
response back unbuffered (read1, so small event-stream chunks are
forwarded as soon as they arrive).

Only POST /model/<approved-model>/(converse-stream|converse|invoke)
is allowed; every other path, model or verb gets 403. Concurrency is
bounded by a semaphore, POSTs are rate-capped per minute, and body
reads have a deadline. Request bodies and auth headers are never
logged: exactly one sanitized completion line per request.
"""

import collections
import http.client
import os
import re
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

import botocore.session
from botocore.auth import SigV4Auth
from botocore.awsrequest import AWSRequest
from botocore.exceptions import BotoCoreError, ClientError

BIND = os.environ.get("AGENTBOX_BEDROCK_BIND", "10.99.0.1")
PORT = int(os.environ.get("AGENTBOX_BEDROCK_PORT", "8765"))
UPSTREAM_BASE = os.environ.get(
    "AGENTBOX_BEDROCK_UPSTREAM_BASE",
    "https://bedrock-runtime.us-east-1.amazonaws.com",
).rstrip("/")
REGION = (
    os.environ.get("AWS_REGION") or os.environ.get("AWS_DEFAULT_REGION") or "us-east-1"
)
PROFILE = os.environ.get("AWS_PROFILE") or "bedrock"
MAX_BODY_BYTES = int(
    os.environ.get("AGENTBOX_BEDROCK_MAX_BODY_BYTES", str(20 * 1024 * 1024))
)
UPSTREAM_TIMEOUT = int(os.environ.get("AGENTBOX_BEDROCK_UPSTREAM_TIMEOUT", "300"))
CLIENT_READ_TIMEOUT = float(
    os.environ.get("AGENTBOX_BEDROCK_CLIENT_READ_TIMEOUT_SECONDS", "30")
)
MAX_CONCURRENT = int(os.environ.get("AGENTBOX_BEDROCK_MAX_CONCURRENT", "4"))
QUEUE_TIMEOUT = float(os.environ.get("AGENTBOX_BEDROCK_QUEUE_TIMEOUT_SECONDS", "10"))
MAX_PER_MINUTE = int(os.environ.get("AGENTBOX_BEDROCK_MAX_REQUESTS_PER_MINUTE", "120"))

# Approved model IDs, mirrored from the local-bedrock provider models
# in the shared OpenCode config (home/ai-agents/opencode/opencode.jsonc).
ALLOWED_MODELS = frozenset(
    {
        "us.anthropic.claude-sonnet-5-5",
        "us.anthropic.claude-haiku-5-5",
        "us.anthropic.claude-opus-5-5",
    }
)
ALLOWED_PATH = re.compile(r"^/model/([^/]+)/(converse-stream|converse|invoke)$")
LOG_PATH_CHARS = re.compile(r"[^A-Za-z0-9/._:-]")
HOP_BY_HOP = {
    "connection",
    "keep-alive",
    "proxy-authenticate",
    "proxy-authorization",
    "te",
    "trailer",
    "transfer-encoding",
    "upgrade",
}

SEMAPHORE = threading.BoundedSemaphore(MAX_CONCURRENT)
_RATE_LOCK = threading.Lock()
_RATE_TIMES = collections.deque()


def load_frozen_credentials():
    """Load fresh credentials for one request (never cached across requests)."""
    session = botocore.session.Session(profile=PROFILE)
    credentials = session.get_credentials()
    if credentials is None:
        raise RuntimeError("no credentials for profile")
    return credentials.get_frozen_credentials()


def rate_allow():
    """Sliding-window per-minute cap for POSTs. Returns True if allowed."""
    now = time.monotonic()
    with _RATE_LOCK:
        while _RATE_TIMES and _RATE_TIMES[0] <= now - 60:
            _RATE_TIMES.popleft()
        if len(_RATE_TIMES) >= MAX_PER_MINUTE:
            return False
        _RATE_TIMES.append(now)
        return True


def connection_tokens(headers):
    """Tokens nominated by Connection headers (also hop-by-hop)."""
    tokens = set()
    for value in headers.get_all("Connection", []) or []:
        for token in value.split(","):
            token = token.strip().lower()
            if token:
                tokens.add(token)
    return tokens


def filter_request_headers(incoming):
    """Drop guest auth/host/framing/hop-by-hop headers; keep the rest."""
    skip = (
        HOP_BY_HOP
        | connection_tokens(incoming)
        | {"authorization", "host", "content-length", "accept-encoding"}
    )
    out = {}
    for name, value in incoming.items():
        lowered = name.lower()
        if lowered in skip or lowered.startswith("x-amz-"):
            continue
        out[name] = value
    out.setdefault("Content-Type", "application/json")
    out["Accept-Encoding"] = "identity"
    return out


def filter_response_headers(response):
    """Drop upstream hop-by-hop/framing headers; we re-chunk downstream."""
    skip = HOP_BY_HOP | connection_tokens(response.headers) | {"content-length"}
    return [
        (name, value)
        for name, value in response.getheaders()
        if name.lower() not in skip
    ]


def safe_log_path(path):
    cleaned = LOG_PATH_CHARS.sub("_", path)[:128]
    return cleaned or "-"


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "agentbox-bedrock-proxy"
    timeout = CLIENT_READ_TIMEOUT

    def log_message(self, fmt, *args):
        # Suppress the default per-request log; _emit_log writes exactly
        # one sanitized completion record per request instead.
        pass

    def _emit_log(self, start):
        method = getattr(self, "_log_method", "-") or "-"
        path = safe_log_path(getattr(self, "_log_path", "-"))
        code = getattr(self, "_log_code", "-")
        elapsed = int((time.monotonic() - start) * 1000)
        line = f"agentbox-bedrock-proxy {method} {path} status={code} ms={elapsed}"
        error = getattr(self, "_log_error", None)
        if error:
            line += " error=" + error
        try:
            sys.stderr.write(line + "\n")
            sys.stderr.flush()
        except OSError:
            pass

    def _reject(self, code, text):
        self._log_code = code
        body = text.encode()
        try:
            self.send_response(code)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            # Close after rejecting: any unread request body bytes must
            # never be parsed as the next request on a reused connection.
            self.send_header("Connection", "close")
            self.close_connection = True
            self.end_headers()
            self._proxy_headers_sent = True
            if self.command != "HEAD":
                self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError, OSError):
            pass

    def _run(self, handler):
        start = time.monotonic()
        self._log_method = self.command or "-"
        self._log_code = "-"
        self._log_error = None
        self._proxy_headers_sent = False
        split = urlsplit(self.path or "-")
        self._req_path = split.path
        self._req_query = split.query
        match = ALLOWED_PATH.match(split.path)
        self._log_path = (
            split.path if match and match.group(1) in ALLOWED_MODELS else "-"
        )
        if not SEMAPHORE.acquire(timeout=QUEUE_TIMEOUT):
            self._reject(503, "busy\n")
            self._emit_log(start)
            return
        try:
            try:
                self.connection.settimeout(CLIENT_READ_TIMEOUT)
            except OSError:
                pass
            handler()
        except (BrokenPipeError, ConnectionResetError):
            if self._log_code == "-":
                self._log_code = 502
        # Last resort for a request thread: any unexpected error must
        # still produce one 502 (if nothing was sent yet) and one log
        # line, never a dropped connection or a traceback in the journal.
        except Exception as exc:  # noqa: BLE001
            self._log_error = type(exc).__name__
            if not self._proxy_headers_sent:
                self._reject(502, "bedrock proxy error\n")
            elif self._log_code == "-":
                self._log_code = 502
        finally:
            SEMAPHORE.release()
            self._emit_log(start)

    def _reject_forbidden(self):
        self._reject(403, "forbidden\n")

    def do_GET(self):
        self._run(self._reject_forbidden)

    def do_HEAD(self):
        self._run(self._reject_forbidden)

    def do_PUT(self):
        self._run(self._reject_forbidden)

    def do_DELETE(self):
        self._run(self._reject_forbidden)

    def do_PATCH(self):
        self._run(self._reject_forbidden)

    def do_OPTIONS(self):
        self._run(self._reject_forbidden)

    def do_TRACE(self):
        self._run(self._reject_forbidden)

    def do_CONNECT(self):
        self._run(self._reject_forbidden)

    def do_POST(self):
        self._run(self._post)

    def _read_body(self, length):
        """Read exactly length bytes before the client-read deadline."""
        deadline = time.monotonic() + CLIENT_READ_TIMEOUT
        chunks = []
        remaining = length
        while remaining > 0:
            left = deadline - time.monotonic()
            if left <= 0:
                return None, 408
            try:
                self.connection.settimeout(left)
            except OSError:
                pass
            try:
                chunk = self.rfile.read(min(65536, remaining))
            except OSError:
                return None, 408
            if not chunk:
                return None, 400
            chunks.append(chunk)
            remaining -= len(chunk)
        try:
            self.connection.settimeout(UPSTREAM_TIMEOUT)
        except OSError:
            pass
        return b"".join(chunks), 200

    def _post(self):
        path = self._req_path
        match = ALLOWED_PATH.match(path)
        if (
            self._req_query
            or not match
            or match.group(1) not in ALLOWED_MODELS
            or any(part in (".", "..") for part in path.split("/"))
        ):
            self._reject(403, "forbidden\n")
            return
        if not rate_allow():
            self._reject(429, "too many requests\n")
            return
        if "chunked" in (self.headers.get("Transfer-Encoding") or "").lower():
            self._reject(411, "length required\n")
            return
        raw_length = self.headers.get("Content-Length")
        if raw_length is None:
            self._reject(411, "length required\n")
            return
        try:
            length = int(raw_length)
        except ValueError:
            self._reject(400, "bad request\n")
            return
        if length < 0:
            self._reject(400, "bad request\n")
            return
        if length > MAX_BODY_BYTES:
            self._reject(413, "request too large\n")
            return
        body, read_status = self._read_body(length)
        if body is None:
            self._reject(
                read_status, "bad request\n" if read_status == 400 else "read timeout\n"
            )
            return

        try:
            frozen = load_frozen_credentials()
        # SSO expired, profile missing or unreadable config: generic 502.
        except (BotoCoreError, ClientError, RuntimeError, OSError, ValueError) as exc:
            self._log_error = "credentials:" + type(exc).__name__
            self._reject(502, "bedrock credentials unavailable\n")
            return

        upstream_url = UPSTREAM_BASE + path
        headers = filter_request_headers(self.headers)
        try:
            aws_request = AWSRequest(
                method="POST", url=upstream_url, headers=headers, data=body
            )
            SigV4Auth(frozen, "bedrock", REGION).add_auth(aws_request)
            signed_headers = dict(aws_request.headers.items())
        except (BotoCoreError, ValueError, TypeError) as exc:
            self._log_error = "signing:" + type(exc).__name__
            self._reject(502, "bedrock signing failed\n")
            return

        parts = urlsplit(upstream_url)
        # main() refuses a non-https UPSTREAM_BASE, so signed requests
        # never leave in cleartext.
        conn = http.client.HTTPSConnection(
            parts.hostname, parts.port, timeout=UPSTREAM_TIMEOUT
        )
        try:
            conn.request("POST", parts.path, body=body, headers=signed_headers)
            response = conn.getresponse()
        except (OSError, http.client.HTTPException) as exc:
            self._log_error = "upstream:" + type(exc).__name__
            try:
                conn.close()
            except OSError:
                pass
            self._reject(502, "bedrock upstream unavailable\n")
            return

        self._log_code = response.status
        try:
            self.send_response(response.status, response.reason)
            for name, value in filter_response_headers(response):
                self.send_header(name, value)
            self.send_header("Transfer-Encoding", "chunked")
            self.send_header("Connection", "close")
            self.close_connection = True
            self.end_headers()
            self._proxy_headers_sent = True
            read_once = getattr(response, "read1", response.read)
            while True:
                chunk = read_once(8192)
                if not chunk:
                    break
                self.wfile.write(b"%x\r\n%s\r\n" % (len(chunk), chunk))
                self.wfile.flush()
            self.wfile.write(b"0\r\n\r\n")
            self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError, OSError):
            pass
        finally:
            try:
                conn.close()
            except OSError:
                pass


class Server(ThreadingHTTPServer):
    daemon_threads = True
    request_queue_size = 64


def check_upstream_base(base):
    """Return an error string if base is not an https URL with a host."""
    parts = urlsplit(base)
    if parts.scheme != "https" or not parts.hostname:
        return f"upstream must be an https URL with a host, got {base!r}"
    if parts.query or parts.fragment or parts.username or parts.password:
        return "upstream must not carry credentials, a query or a fragment"
    return None


def main():
    error = check_upstream_base(UPSTREAM_BASE)
    if error:
        sys.stderr.write(f"agentbox-bedrock-proxy: refusing to start: {error}\n")
        sys.stderr.flush()
        sys.exit(2)
    server = Server((BIND, PORT), Handler)
    sys.stderr.write(
        f"agentbox-bedrock-proxy listening on {BIND}:{PORT} "
        f"upstream={UPSTREAM_BASE} profile={PROFILE} region={REGION}\n"
    )
    sys.stderr.flush()
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
