#!/usr/bin/env python3
"""Upload a local video to NVIDIA VSS and request a summary.

This client uses only Python's standard library so it can run on a Windows
machine without installing packages.
"""

from __future__ import annotations

import argparse
import datetime as dt
import http.client
import json
import mimetypes
import os
from pathlib import Path
import re
import ssl
import sys
import time
from typing import Any
from urllib.error import HTTPError, URLError
from urllib.parse import urljoin, urlparse, urlunparse
from urllib.request import Request, urlopen


DEFAULT_PROMPT = (
    'Describe in detail what happens in the uploaded video "{sensor_id}". '
    "Include timestamp ranges, visible people, vehicles, objects, actions, "
    "environmental conditions, and anything unusual. Return a concise "
    "timestamped summary in plain English."
)


class VssClientError(RuntimeError):
    pass


def utc_stamp() -> str:
    return dt.datetime.now(dt.UTC).strftime("%Y%m%d-%H%M%S")


def sanitize_filename(name: str) -> str:
    """VSS 3.1 rejects whitespace in upload filenames."""
    safe = re.sub(r"\s+", "_", name.strip())
    safe = re.sub(r"[^A-Za-z0-9._()-]+", "_", safe)
    return safe or "uploaded_video.mp4"


def normalize_agent_url(value: str) -> str:
    value = value.strip().rstrip("/")
    if not value:
        raise VssClientError("agent URL or host is required")
    if "://" not in value:
        if ":" in value:
            value = f"http://{value}"
        else:
            value = f"http://{value}:8000"
    return value.rstrip("/")


def join_url(base: str, path: str) -> str:
    return urljoin(base.rstrip("/") + "/", path.lstrip("/"))


def auth_headers(token: str | None) -> dict[str, str]:
    if not token:
        return {}
    return {"Authorization": f"Bearer {token}"}


def read_http_error(error: HTTPError) -> str:
    try:
        body = error.read().decode("utf-8", errors="replace")
    except Exception:
        body = ""
    return body or error.reason or str(error)


def request_json(
    method: str,
    url: str,
    *,
    payload: Any | None = None,
    headers: dict[str, str] | None = None,
    timeout: int = 60,
) -> Any:
    body: bytes | None = None
    request_headers = {"Accept": "application/json", **(headers or {})}
    if payload is not None:
        body = json.dumps(payload).encode("utf-8")
        request_headers["Content-Type"] = "application/json"

    req = Request(url, data=body, headers=request_headers, method=method.upper())
    try:
        with urlopen(req, timeout=timeout) as resp:
            raw = resp.read()
    except HTTPError as exc:
        raise VssClientError(f"{method} {url} failed: HTTP {exc.code}: {read_http_error(exc)}") from exc
    except URLError as exc:
        raise VssClientError(f"{method} {url} failed: {exc.reason}") from exc
    except TimeoutError as exc:
        raise VssClientError(f"{method} {url} timed out after {timeout}s") from exc

    if not raw:
        return None
    text = raw.decode("utf-8", errors="replace")
    try:
        return json.loads(text)
    except json.JSONDecodeError:
        return text


def upload_put(
    url: str,
    video_path: Path,
    *,
    content_type: str,
    headers: dict[str, str],
    timeout: int,
    chunk_size: int = 1024 * 1024,
) -> tuple[int, str, Any]:
    parsed = urlparse(url)
    if parsed.scheme not in {"http", "https"}:
        raise VssClientError(f"Unsupported upload URL scheme: {parsed.scheme}")

    conn_cls = http.client.HTTPSConnection if parsed.scheme == "https" else http.client.HTTPConnection
    context = ssl.create_default_context() if parsed.scheme == "https" else None
    host = parsed.hostname
    if not host:
        raise VssClientError(f"Upload URL has no hostname: {url}")

    port = parsed.port
    path = parsed.path or "/"
    if parsed.query:
        path += f"?{parsed.query}"

    conn_kwargs: dict[str, Any] = {"timeout": timeout}
    if context is not None:
        conn_kwargs["context"] = context
    conn = conn_cls(host, port, **conn_kwargs)
    size = video_path.stat().st_size

    started = time.time()
    sent = 0
    try:
        conn.putrequest("PUT", path)
        conn.putheader("Content-Type", content_type)
        conn.putheader("Content-Length", str(size))
        for key, value in headers.items():
            conn.putheader(key, value)
        conn.endheaders()

        with video_path.open("rb") as fh:
            while True:
                chunk = fh.read(chunk_size)
                if not chunk:
                    break
                conn.send(chunk)
                sent += len(chunk)
                if size > 20 * chunk_size:
                    pct = sent * 100 / size
                    print(f"upload {pct:5.1f}% ({sent}/{size} bytes)", end="\r", flush=True)

        if size > 20 * chunk_size:
            print()

        resp = conn.getresponse()
        raw = resp.read()
        text = raw.decode("utf-8", errors="replace") if raw else ""
        try:
            parsed_body: Any = json.loads(text) if text else None
        except json.JSONDecodeError:
            parsed_body = text
        elapsed = time.time() - started
        print(f"uploaded {sent} bytes in {elapsed:.1f}s")
        return resp.status, resp.reason, parsed_body
    except OSError as exc:
        raise VssClientError(f"PUT {url} failed after {sent} bytes: {exc}") from exc
    finally:
        conn.close()


def maybe_rewrite_upload_url(upload_url: str, agent_url: str, vst_base_url: str | None) -> str:
    parsed = urlparse(upload_url)
    if vst_base_url:
        replacement = urlparse(normalize_agent_url(vst_base_url))
        return urlunparse(
            (
                replacement.scheme,
                replacement.netloc,
                parsed.path,
                parsed.params,
                parsed.query,
                parsed.fragment,
            )
        )

    if parsed.hostname in {"localhost", "127.0.0.1", "0.0.0.0"}:
        agent = urlparse(agent_url)
        host = agent.hostname or parsed.hostname
        port = parsed.port or 30888
        netloc = f"{host}:{port}"
        return urlunparse((parsed.scheme, netloc, parsed.path, parsed.params, parsed.query, parsed.fragment))

    return upload_url


def discover_openapi(agent_url: str, headers: dict[str, str], timeout: int) -> dict[str, Any] | None:
    try:
        spec = request_json("GET", join_url(agent_url, "/openapi.json"), headers=headers, timeout=timeout)
    except VssClientError as exc:
        print(f"openapi discovery skipped: {exc}")
        return None
    return spec if isinstance(spec, dict) else None


def choose_summary_endpoint(spec: dict[str, Any] | None, explicit: str | None) -> str:
    if explicit:
        return explicit
    paths = set((spec or {}).get("paths", {}).keys())
    for candidate in ("/v1/workflow", "/generate", "/v1/chat/completions", "/v1/chat", "/chat"):
        if not paths or candidate in paths:
            return candidate
    return "/v1/workflow"


def build_summary_request(endpoint: str, prompt: str) -> dict[str, Any]:
    if endpoint in {"/v1/workflow", "/generate"} or endpoint.endswith("/workflow"):
        return {"input_message": prompt}
    if endpoint == "/v1/chat/completions":
        return {
            "model": "vss-agent",
            "messages": [{"role": "user", "content": prompt}],
            "stream": False,
            "temperature": 0.0,
        }
    return {"messages": [{"role": "user", "content": prompt}], "temperature": 0.0}


def extract_summary(response: Any) -> str:
    if isinstance(response, str):
        return response
    if not isinstance(response, dict):
        return json.dumps(response, indent=2)
    value = response.get("value")
    if isinstance(value, str):
        return value
    if value is not None:
        return json.dumps(value, indent=2)
    choices = response.get("choices")
    if isinstance(choices, list) and choices:
        message = choices[0].get("message", {}) if isinstance(choices[0], dict) else {}
        content = message.get("content") if isinstance(message, dict) else None
        if isinstance(content, str):
            return content
    return json.dumps(response, indent=2)


def write_json(path: Path, data: Any) -> None:
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False), encoding="utf-8")


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Upload a video to VSS and request a summary.")
    parser.add_argument("--agent-url", "--host", dest="agent_url", required=True, help="VSS Agent URL or host/IP. Bare IP defaults to http://IP:8000.")
    parser.add_argument("--video", required=True, help="Local MP4/video file to upload.")
    parser.add_argument("--prompt", default=None, help="Custom summary prompt. {sensor_id} is replaced after upload.")
    parser.add_argument("--summary-endpoint", default=None, help="Override summary endpoint, e.g. /v1/workflow or /v1/chat/completions.")
    parser.add_argument("--vst-base-url", default=None, help="Override the scheme/host/port of the VST upload URL, e.g. http://3.15.151.25:30888.")
    parser.add_argument("--token", default=os.environ.get("VSS_API_TOKEN"), help="Optional bearer token. Defaults to VSS_API_TOKEN.")
    parser.add_argument("--out-dir", default="runs/vss_remote_upload", help="Directory for run artifacts.")
    parser.add_argument("--timeout", type=int, default=900, help="HTTP timeout in seconds.")
    parser.add_argument("--skip-summary", action="store_true", help="Only upload the video.")
    parser.add_argument("--dry-run", action="store_true", help="Discover endpoints and print planned requests without upload/summary.")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    agent_url = normalize_agent_url(args.agent_url)
    video_path = Path(args.video).expanduser().resolve()
    if not video_path.exists():
        raise VssClientError(f"video file not found: {video_path}")
    if not video_path.is_file():
        raise VssClientError(f"video path is not a file: {video_path}")

    run_dir = Path(args.out_dir).expanduser().resolve() / utc_stamp()
    run_dir.mkdir(parents=True, exist_ok=True)
    headers = auth_headers(args.token)

    print(f"agent: {agent_url}")
    print(f"video: {video_path}")
    print(f"run:   {run_dir}")

    spec = discover_openapi(agent_url, headers, min(args.timeout, 20))
    paths = sorted((spec or {}).get("paths", {}).keys())
    if paths:
        write_json(run_dir / "openapi-paths.json", paths)
        print("openapi: discovered")
    else:
        print("openapi: not available")

    upload_endpoint = "/api/v1/videos"
    if spec and upload_endpoint not in (spec.get("paths") or {}):
        print(f"warning: {upload_endpoint} not listed in OpenAPI; trying it anyway")

    summary_endpoint = choose_summary_endpoint(spec, args.summary_endpoint)
    print(f"summary endpoint: {summary_endpoint}")

    upload_filename = sanitize_filename(video_path.name)
    upload_request = {"filename": upload_filename, "embedding": False}
    write_json(run_dir / "upload-url-request.json", upload_request)

    if args.dry_run:
        plan = {
            "agent_url": agent_url,
            "upload_url_request": join_url(agent_url, upload_endpoint),
            "upload_request": upload_request,
            "summary_endpoint": join_url(agent_url, summary_endpoint),
        }
        write_json(run_dir / "dry-run-plan.json", plan)
        print(json.dumps(plan, indent=2))
        return 0

    print("requesting upload URL...")
    upload_url_response = request_json(
        "POST",
        join_url(agent_url, upload_endpoint),
        payload=upload_request,
        headers=headers,
        timeout=min(args.timeout, 120),
    )
    write_json(run_dir / "upload-url-response.json", upload_url_response)
    if not isinstance(upload_url_response, dict) or not upload_url_response.get("url"):
        raise VssClientError(f"unexpected upload URL response: {upload_url_response!r}")

    returned_upload_url = str(upload_url_response["url"])
    effective_upload_url = maybe_rewrite_upload_url(returned_upload_url, agent_url, args.vst_base_url)
    if effective_upload_url != returned_upload_url:
        print(f"rewrote upload URL:\n  from {returned_upload_url}\n  to   {effective_upload_url}")

    content_type = mimetypes.guess_type(video_path.name)[0] or "video/mp4"
    print("uploading video bytes...")
    status, reason, upload_response = upload_put(
        effective_upload_url,
        video_path,
        content_type=content_type,
        headers=headers,
        timeout=args.timeout,
    )
    write_json(run_dir / "upload-response.json", {"status": status, "reason": reason, "body": upload_response})
    if status < 200 or status >= 300:
        raise VssClientError(f"upload failed: HTTP {status} {reason}: {upload_response}")

    if args.skip_summary:
        print("summary skipped")
        return 0

    sensor_id = upload_filename.rsplit(".", 1)[0]
    if isinstance(upload_response, dict):
        # VSS/VST indexes the uploaded video by filename stem. The response also
        # includes UUID-like sensorId/streamId values, but the agent's
        # video_understanding tool expects the listed video name.
        sensor_id = str(upload_response.get("filename") or upload_response.get("name") or sensor_id)
        sensor_id = sensor_id.rsplit(".", 1)[0]

    prompt_template = args.prompt or DEFAULT_PROMPT
    prompt = prompt_template.format(sensor_id=sensor_id, filename=upload_filename)
    summary_request = build_summary_request(summary_endpoint, prompt)
    write_json(run_dir / "summary-request.json", summary_request)

    print("requesting summary...")
    summary_response = request_json(
        "POST",
        join_url(agent_url, summary_endpoint),
        payload=summary_request,
        headers=headers,
        timeout=args.timeout,
    )
    write_json(run_dir / "summary-response.json", summary_response)
    summary = extract_summary(summary_response)
    (run_dir / "summary.md").write_text(summary + "\n", encoding="utf-8")

    print("\n=== VSS SUMMARY ===")
    print(summary)
    print(f"\nsaved: {run_dir}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except VssClientError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        raise SystemExit(2)
