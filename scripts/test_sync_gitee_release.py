#!/usr/bin/env python3
"""Unit and mock-HTTP tests for scripts/sync_gitee_release.py."""

from __future__ import annotations

from contextlib import contextmanager, redirect_stderr, redirect_stdout
from copy import deepcopy
from email.parser import BytesParser
from email.policy import default as email_default_policy
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import io
import json
import os
from pathlib import Path
import ssl
import sys
import tempfile
import threading
import unittest
from unittest import mock
import urllib.error
import urllib.parse
import urllib.request

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sync_gitee_release as sgr  # noqa: E402


class MockGiteeState:
    def __init__(self, expected_token: str) -> None:
        self.lock = threading.Lock()
        self.expected_token = expected_token
        self.next_release_id = 100
        self.next_file_id = 500
        self.releases: dict[int, dict[str, object]] = {}
        self.attachments: dict[int, list[dict[str, object]]] = {}
        self.requests: list[tuple[str, str, dict[str, object] | None]] = []
        self.force_500_with_token = False
        self.reject_non_tag_commitish = False
        self.page_limit = 100
        self.fail_page: tuple[str, int] | None = None
        self.deletes_before_failure: int | None = None
        self.keep_deleted_files = False
        self.upload_status_sequence: list[int] = []
        self.upload_errors: dict[str, int] = {}
        self.upload_attempts = 0


def make_handler(state: MockGiteeState):
    class MockGiteeHandler(BaseHTTPRequestHandler):
        def log_message(self, format: str, *args: object) -> None:
            return

        def _send_json(
            self, code: int, payload: object, headers: dict[str, str] | None = None
        ) -> None:
            body = json.dumps(payload).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            for name, value in (headers or {}).items():
                self.send_header(name, value)
            self.end_headers()
            self.wfile.write(body)

        def _send_page(
            self, parsed: urllib.parse.ParseResult, items: list[dict[str, object]]
        ) -> None:
            query = urllib.parse.parse_qs(parsed.query)
            page = int(query.get("page", ["1"])[0])
            per_page = int(query.get("per_page", ["20"])[0])
            if page < 1 or per_page < 1:
                self._send_json(400, {"message": "Invalid pagination"})
                return
            details: dict[str, object] = {"page": page, "per_page": per_page}
            state.requests.append(("GET", parsed.path, details))
            if state.fail_page == (parsed.path, page):
                self._send_json(503, {"message": "Page unavailable"})
                return

            size = min(per_page, state.page_limit)
            start = (page - 1) * size
            page_items = items[start : start + size]
            details["count"] = len(page_items)
            last_page = max(1, (len(items) + size - 1) // size)
            headers = {"total_page": str(last_page), "total_count": str(len(items))}
            if page < last_page:
                base = f"http://{self.headers['Host']}{parsed.path}?per_page={per_page}&page="
                headers["Link"] = f'<{base}{page + 1}>; rel="next", <{base}{last_page}>; rel="last"'
            self._send_json(200, page_items, headers)

        def _check_auth(self) -> bool:
            auth = self.headers.get("Authorization", "")
            return auth == f"token {state.expected_token}"

        def _read_body(self) -> bytes:
            length = int(self.headers.get("Content-Length", "0") or "0")
            return self.rfile.read(length) if length > 0 else b""

        def do_GET(self) -> None:
            if not self._check_auth():
                self._send_json(401, {"message": "Unauthorized"})
                return

            parsed = urllib.parse.urlparse(self.path)
            parts = [p for p in parsed.path.split("/") if p]

            with state.lock:
                if state.force_500_with_token:
                    self._send_json(
                        500,
                        {"message": f"Internal error token={state.expected_token}"},
                    )
                    return

                # /api/v5/repos/{owner}/{repo}/releases
                if len(parts) == 6 and parts[5] == "releases":
                    self._send_page(parsed, list(state.releases.values()))
                    return

                # /api/v5/repos/{owner}/{repo}/releases/tags/{tag}
                if len(parts) == 8 and parts[5] == "releases" and parts[6] == "tags":
                    state.requests.append(("GET", parsed.path, None))
                    tag = urllib.parse.unquote(parts[7])
                    for rel in state.releases.values():
                        if rel.get("tag_name") == tag:
                            self._send_json(200, dict(rel))
                            return
                    self._send_json(404, {"message": "Not Found"})
                    return

                # /api/v5/repos/{owner}/{repo}/releases/{id}/attach_files
                if len(parts) == 8 and parts[5] == "releases" and parts[7] == "attach_files":
                    rel_id = int(parts[6])
                    if rel_id not in state.releases:
                        self._send_json(404, {"message": "Release not found"})
                        return
                    items = [
                        {"id": att["id"], "name": att["name"], "size": att["size"]}
                        for att in state.attachments.get(rel_id, [])
                    ]
                    self._send_page(parsed, items)
                    return

            self._send_json(404, {"message": "Unknown GET path"})

        def do_POST(self) -> None:
            parsed = urllib.parse.urlparse(self.path)
            parts = [p for p in parsed.path.split("/") if p]

            # /api/v5/repos/{owner}/{repo}/releases
            if len(parts) == 6 and parts[5] == "releases":
                if not self._check_auth():
                    self._send_json(401, {"message": "Unauthorized"})
                    return
                payload = json.loads(self._read_body().decode("utf-8"))
                with state.lock:
                    state.requests.append(("POST", parsed.path, payload))
                    if (
                        state.reject_non_tag_commitish
                        and payload.get("target_commitish") != payload.get("tag_name")
                    ):
                        self._send_json(404, {"message": "Not Found commitish"})
                        return
                    rel_id = state.next_release_id
                    state.next_release_id += 1
                    record = {
                        "id": rel_id,
                        "tag_name": payload["tag_name"],
                        "name": payload["name"],
                        "body": payload["body"],
                        "target_commitish": payload["target_commitish"],
                        "prerelease": payload["prerelease"],
                    }
                    state.releases[rel_id] = record
                    state.attachments.setdefault(rel_id, [])
                self._send_json(201, record)
                return

            # /api/v5/repos/{owner}/{repo}/releases/{id}/attach_files
            if len(parts) == 8 and parts[5] == "releases" and parts[7] == "attach_files":
                # Snapshot completed attachments when the request arrives, before reading its body.
                rel_id = int(parts[6])
                with state.lock:
                    upload: dict[str, object] = {
                        "attached_at_start": {item["name"] for item in state.attachments.get(rel_id, [])}
                    }
                    state.requests.append(("POST_FILE", parsed.path, upload))
                    state.upload_attempts += 1
                if not self._check_auth():
                    self._send_json(401, {"message": "Unauthorized"})
                    return
                content_type = self.headers.get("Content-Type", "")
                header_bytes = (
                    f"Content-Type: {content_type}\r\nMIME-Version: 1.0\r\n\r\n"
                ).encode("utf-8")
                msg = BytesParser(policy=email_default_policy).parsebytes(
                    header_bytes + self._read_body()
                )
                form_token = None
                uploaded_name = None
                uploaded_bytes = b""
                for part in msg.iter_parts():
                    name = part.get_param("name", header="content-disposition")
                    filename = part.get_filename()
                    payload_bytes = part.get_payload(decode=True) or b""
                    if name == "access_token":
                        form_token = payload_bytes.decode("utf-8")
                    elif name == "file":
                        uploaded_name = filename
                        uploaded_bytes = payload_bytes

                if form_token != state.expected_token or not uploaded_name:
                    self._send_json(400, {"message": "Missing access_token or file"})
                    return

                with state.lock:
                    upload.update(name=uploaded_name, size=len(uploaded_bytes))
                    forced_status = (
                        state.upload_status_sequence.pop(0)
                        if state.upload_status_sequence
                        else state.upload_errors.get(uploaded_name)
                    )
                    if forced_status is not None and forced_status >= 400:
                        upload["status"] = forced_status
                        self._send_json(
                            forced_status,
                            {"message": f"Forced error {forced_status} token={state.expected_token}"},
                        )
                        return

                    file_id = state.next_file_id
                    state.next_file_id += 1
                    att = {
                        "id": file_id,
                        "name": uploaded_name,
                        "size": len(uploaded_bytes),
                        "content": uploaded_bytes,
                    }
                    state.attachments.setdefault(rel_id, []).append(att)
                self._send_json(201, {"id": file_id, "name": uploaded_name})
                return

            self._send_json(404, {"message": "Unknown POST path"})

        def do_PATCH(self) -> None:
            if not self._check_auth():
                self._send_json(401, {"message": "Unauthorized"})
                return
            parsed = urllib.parse.urlparse(self.path)
            parts = [p for p in parsed.path.split("/") if p]
            raw = self._read_body()
            if len(parts) == 7 and parts[5] == "releases":
                rel_id = int(parts[6])
                payload = json.loads(raw.decode("utf-8"))
                with state.lock:
                    state.requests.append(("PATCH", parsed.path, payload))
                    if rel_id not in state.releases:
                        self._send_json(404, {"message": "Not Found"})
                        return
                    if not payload.get("tag_name"):
                        self._send_json(400, {"message": "tag_name is missing"})
                        return
                    state.releases[rel_id].update(
                        {
                            "tag_name": payload["tag_name"],
                            "name": payload["name"],
                            "body": payload["body"],
                            "prerelease": payload["prerelease"],
                        }
                    )
                    updated = dict(state.releases[rel_id])
                self._send_json(200, updated)
                return

            self._send_json(404, {"message": "Unknown PATCH path"})

        def do_DELETE(self) -> None:
            if not self._check_auth():
                self._send_json(401, {"message": "Unauthorized"})
                return
            parsed = urllib.parse.urlparse(self.path)
            parts = [p for p in parsed.path.split("/") if p]
            if len(parts) == 9 and parts[5] == "releases" and parts[7] == "attach_files":
                rel_id = int(parts[6])
                file_id = int(parts[8])
                with state.lock:
                    state.requests.append(("DELETE", parsed.path, {"file_id": file_id}))
                    if state.deletes_before_failure == 0:
                        self._send_json(403, {"message": "Delete forbidden"})
                        return
                    current = state.attachments.get(rel_id, [])
                    remaining = [att for att in current if att["id"] != file_id]
                    if len(remaining) == len(current):
                        self._send_json(404, {"message": "Attachment not found"})
                        return
                    if state.deletes_before_failure is not None:
                        state.deletes_before_failure -= 1
                    if not state.keep_deleted_files:
                        state.attachments[rel_id] = remaining
                self.send_response(204)
                self.end_headers()
                return
            with state.lock:
                state.requests.append(("DELETE", parsed.path, None))
            self._send_json(404, {"message": "Unknown DELETE path"})

    return MockGiteeHandler


class SyncGiteeReleaseTest(unittest.TestCase):
    releases_path = "/api/v5/repos/ZoomEnterprise/kazumi-plus/releases"
    priority_assets = (
        "SHA256SUMS.txt",
        "Kazumi-Plus-v0.2.10-windows-x64-setup.exe",
        "Kazumi-Plus-v0.2.10-android-tv.apk",
        "Kazumi-Plus-v0.2.10-android-mobile-arm64.apk",
    )

    def setUp(self) -> None:
        self.token = "secret-gitee-token-12345"
        self.state = MockGiteeState(self.token)
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), make_handler(self.state))
        self.port = self.server.server_address[1]
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.api_base = f"http://127.0.0.1:{self.port}/api/v5"

    def tearDown(self) -> None:
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=5)

    def seed_release(self, release_id: int, tag: str, *filenames: str) -> None:
        self.state.releases[release_id] = {
            "id": release_id,
            "tag_name": tag,
            "name": f"Release {tag}",
            "body": f"Original notes for {tag}",
            "target_commitish": tag,
            "prerelease": False,
            "assets": [
                {
                    "name": f"Source code ({ext})",
                    "browser_download_url": f"{self.api_base}/archive/{tag}.{ext}",
                }
                for ext in ("zip", "tar.gz")
            ],
        }
        self.state.attachments[release_id] = []
        for name in filenames:
            content = name.encode("utf-8")
            self.state.attachments[release_id].append({
                "id": self.state.next_file_id,
                "name": name,
                "size": len(content),
                "content": content,
            })
            self.state.next_file_id += 1

    def make_assets(self, *names: str) -> Path:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        assets = Path(temporary.name)
        for name in names:
            (assets / name).write_bytes(name.encode("utf-8"))
        return assets

    def posted_files(self) -> list[dict[str, object]]:
        return [data for method, _, data in self.state.requests if method == "POST_FILE" and data is not None]

    def sync(self, assets_dir: Path | None, tag: str = "v0.2.10", **upload_options) -> None:
        with mock.patch.dict(os.environ, {"GITEE_TOKEN": self.token}):
            sgr.sync_release(
                owner="ZoomEnterprise",
                repo="kazumi-plus",
                tag=tag,
                title=f"Release {tag}",
                notes_file=None,
                body=f"Updated notes for {tag}",
                target_commitish=tag,
                prerelease=False,
                assets_dir=assets_dir,
                api_base=self.api_base,
                **upload_options,
            )

    def test_prunes_all_historical_attachments_and_verifies_before_upload(self) -> None:
        self.state.page_limit = 1
        self.seed_release(9, "v0.2.9", "app.apk", "app.apk", "SHA256SUMS.txt")
        self.seed_release(8, "v0.2.8", "app.apk", "portable.zip")
        old_releases = deepcopy(self.state.releases)
        self.seed_release(10, "v0.2.10", "keep.zip")
        keep = deepcopy(self.state.attachments[10][0])
        expected_deletes = [
            f"{self.releases_path}/{release_id}/attach_files/{attachment['id']}"
            for release_id in old_releases
            for attachment in self.state.attachments[release_id]
        ]

        self.sync(self.make_assets("app.apk", "SHA256SUMS.txt"))

        self.assertEqual(set(self.state.releases), {8, 9, 10})
        self.assertIn(keep, self.state.attachments[10])
        self.assertCountEqual(
            [file["name"] for file in self.state.attachments[10]],
            ["keep.zip", "app.apk", "SHA256SUMS.txt"],
        )
        requests = self.state.requests
        deletes = [path for method, path, _ in requests if method == "DELETE"]
        self.assertCountEqual(deletes, expected_deletes)
        first_upload = [method for method, _, _ in requests].index("POST_FILE")
        pages = {
            (path, data["page"])
            for method, path, data in requests[:first_upload]
            if method == "GET" and data
        }
        self.assertIn((self.releases_path, 2), pages)
        for release_id, original in old_releases.items():
            with self.subTest(tag=original["tag_name"]):
                self.assertEqual(self.state.releases[release_id], original)
                self.assertEqual(self.state.attachments[release_id], [])
                path = f"{self.releases_path}/{release_id}/attach_files"
                self.assertIn((path, 2), pages)
                last_delete = max(
                    i for i, (method, url, _) in enumerate(requests)
                    if method == "DELETE" and url.startswith(path + "/")
                )
                verified_pages = [
                    (data["page"], data["count"])
                    for method, url, data in requests[last_delete + 1 : first_upload]
                    if method == "GET" and url == path
                ]
                self.assertIn((1, 0), verified_pages, f"{path} must be empty before upload")

    def test_late_or_manual_historical_sync_keeps_newer_assets_without_backfill(self) -> None:
        self.state.page_limit = 1
        self.seed_release(8, "v0.2.8")
        self.seed_release(10, "v0.2.10", "app.apk")
        newer_release = deepcopy(self.state.releases[10])
        newer_files = deepcopy(self.state.attachments[10])
        assets = self.make_assets("app.apk")

        for historical_tag in ("v0.2.9", "v0.2.8"):
            with self.subTest(tag=historical_tag):
                self.sync(assets, tag=historical_tag)
                self.assertEqual(self.state.releases[10], newer_release)
                self.assertEqual(self.state.attachments[10], newer_files)
                self.assertEqual(self.state.upload_attempts, 0)
                self.assertTrue(all(method == "GET" for method, _, _ in self.state.requests))

    def assert_failed_cleanup_can_retry(
        self, *, expected_remaining: int | None = None, **failure: object
    ) -> None:
        self.state.page_limit = 1
        self.seed_release(9, "v0.2.9", "app.apk", "checksums.txt")
        self.seed_release(8, "v0.2.8", "portable.zip")
        assets = self.make_assets("new.apk")
        with mock.patch.multiple(self.state, **failure):
            with self.assertRaises(RuntimeError):
                self.sync(assets)
        self.assertEqual(self.state.upload_attempts, 0)
        if expected_remaining is not None:
            remaining = sum(len(self.state.attachments[release_id]) for release_id in (9, 8))
            self.assertEqual(remaining, expected_remaining)

        self.sync(assets)

        files_by_tag = {
            release["tag_name"]: [item["name"] for item in self.state.attachments[release_id]]
            for release_id, release in self.state.releases.items()
        }
        self.assertEqual(files_by_tag, {"v0.2.8": [], "v0.2.9": [], "v0.2.10": ["new.apk"]})

    def test_repeated_or_malformed_page_is_not_an_empty_inventory(self) -> None:
        for pages in (([{"id": 1}], [{"id": 1}]), ([{"id": False}],), (None,)):
            with self.subTest(pages=pages), mock.patch.object(sgr, "api_request", side_effect=pages) as api:
                with self.assertRaises(RuntimeError):
                    sgr.list_pages(self.releases_path, self.token)
                self.assertTrue(all(call.args[0] == "GET" for call in api.call_args_list))

    @contextmanager
    def intercept_inventory_reads(self, path, read_page):
        urlopen = urllib.request.urlopen
        pages = []

        def open_request(request, *args, **kwargs):
            url = urllib.parse.urlsplit(request.full_url)
            if request.get_method() == "GET" and url.path == path:
                page = int(urllib.parse.parse_qs(url.query)["page"][0])
                pages.append(page)
                return read_page(page, pages.count(page), lambda: urlopen(request, *args, **kwargs))
            return urlopen(request, *args, **kwargs)

        with mock.patch.object(urllib.request, "urlopen", open_request):
            yield pages

    def test_release_page_timeouts_resume_ordered_backfill(self) -> None:
        self.state.page_limit = 1
        self.seed_release(8, "v0.2.8")
        self.seed_release(10, "v0.2.10", self.priority_assets[0])
        self.seed_release(9, "v0.2.9", "old.apk")
        assets = self.make_assets(*self.priority_assets, "extra.zip")

        def read_page(page, attempt, fetch):
            if page in (2, 3) and attempt == 1:
                timeout = TimeoutError(f"_ssl.c:983: The handshake operation timed out {self.token}")
                raise urllib.error.URLError(timeout)
            response = fetch()
            if page == 2 and attempt == 2:
                response.headers.replace_header("total_page", "2")
                response.read = mock.Mock(side_effect=TimeoutError(f"response body timed out {self.token}"))
            elif page == 2:
                # Only the failed response claims page 2 is the last page.
                del response.headers["total_page"]
            return response

        log = io.StringIO()
        with (
            self.intercept_inventory_reads(self.releases_path, read_page) as pages,
            mock.patch.object(sgr.time, "sleep") as sleep,
            redirect_stderr(log), redirect_stdout(log),
        ):
            self.sync(assets, skip_existing_same_size=True)

        self.assertEqual(pages, [1, 2, 2, 2, 3, 3])
        self.assertEqual(sleep.call_args_list, [mock.call(5), mock.call(10), mock.call(5)])
        self.assertNotIn(self.token, log.getvalue())
        self.assertEqual(self.state.attachments[9], [])
        names = [item["name"] for item in self.posted_files()]
        self.assertEqual(names, [*self.priority_assets[1:], "extra.zip"])

    def test_exhausted_attachment_page_timeout_preserves_all_history(self) -> None:
        self.state.page_limit = 1
        self.seed_release(8, "v0.2.8", "pending.zip")
        self.seed_release(9, "v0.2.9", "old.apk", "portable.zip")
        original = deepcopy(self.state.attachments)
        path = f"{self.releases_path}/9/attach_files"

        def read_page(page, _attempt, fetch):
            if page == 2:
                raise urllib.error.URLError(TimeoutError(f"read timed out {self.token}"))
            return fetch()

        log = io.StringIO()
        with (
            self.intercept_inventory_reads(path, read_page) as pages,
            mock.patch.object(sgr.time, "sleep") as sleep,
            redirect_stderr(log), redirect_stdout(log),
            self.assertRaises(RuntimeError) as failure,
        ):
            self.sync(self.make_assets("new.apk"))

        self.assertIn(f"{path}?page=2", str(failure.exception))
        self.assertNotIn(self.token, str(failure.exception))
        self.assertEqual(pages, [1, 2, 2, 2])
        self.assertEqual(sleep.call_args_list, [mock.call(5), mock.call(10)])
        self.assertTrue(log.getvalue().strip())
        self.assertNotIn(self.token, log.getvalue())
        self.assertEqual(self.state.attachments, original)
        self.assertEqual({method for method, _, _ in self.state.requests}, {"GET"})
        self.assertEqual(self.state.upload_attempts, 0)

    def test_inventory_http_and_non_timeout_url_errors_are_not_retried(self) -> None:
        url = f"http://127.0.0.1:{self.port}{self.releases_path}"
        for error in (
            urllib.error.HTTPError(url, 504, "Gateway Timeout", {}, None),
            urllib.error.URLError(ssl.SSLCertVerificationError("certificate verify failed")),
            urllib.error.URLError("timed out"),
        ):
            with (
                self.subTest(error=str(error)),
                mock.patch.object(urllib.request, "urlopen", side_effect=error) as open_url,
                mock.patch.object(sgr.time, "sleep") as sleep,
            ):
                with self.assertRaises(RuntimeError):
                    sgr.list_pages(url, self.token)
                open_url.assert_called_once()
                sleep.assert_not_called()

    def test_non_inventory_requests_do_not_retry_transport_timeouts(self) -> None:
        metadata = dict(tag="v0.2.10", title="Release", body="Notes", target_commitish="main", prerelease=False)
        for method, operation, kwargs in (
            ("GET", sgr.get_release_by_tag, {"tag": "v0.2.10"}),
            ("POST", sgr.upsert_release, {**metadata, "existing_id": None}),
            ("PATCH", sgr.upsert_release, {**metadata, "existing_id": 10}),
            ("DELETE", sgr.delete_attachment, {"release_id": 9, "file_id": 500}),
        ):
            error = urllib.error.URLError(TimeoutError("timed out"))
            with (
                self.subTest(method=method),
                mock.patch.object(urllib.request, "urlopen", side_effect=error) as open_url,
                mock.patch.object(sgr.time, "sleep") as sleep,
            ):
                with self.assertRaises((RuntimeError, TimeoutError)):
                    operation(api_base=self.api_base, owner="owner", repo="repo", token=self.token, **kwargs)
                open_url.assert_called_once()
                self.assertEqual(open_url.call_args.args[0].get_method(), method)
                sleep.assert_not_called()

    def test_later_release_page_failure_blocks_upload_until_rerun(self) -> None:
        self.assert_failed_cleanup_can_retry(fail_page=(self.releases_path, 2), expected_remaining=3)

    def test_later_attachment_page_failure_blocks_upload_until_rerun(self) -> None:
        self.assert_failed_cleanup_can_retry(
            fail_page=(f"{self.releases_path}/9/attach_files", 2), expected_remaining=3,
        )

    def test_partial_delete_failure_blocks_upload_until_rerun(self) -> None:
        self.assert_failed_cleanup_can_retry(deletes_before_failure=1, expected_remaining=2)

    def test_successful_delete_with_remaining_files_blocks_upload_until_rerun(self) -> None:
        self.assert_failed_cleanup_can_retry(
            keep_deleted_files=True, deletes_before_failure=3, expected_remaining=3
        )

    def test_delete_404_requires_confirmation_that_the_file_is_gone(self) -> None:
        self.seed_release(9, "v0.2.9", "old.apk")
        assets = self.make_assets("new.apk")
        missing = sgr.GiteeApiError(404, "Not Found", self.releases_path)
        with mock.patch.object(sgr, "delete_attachment", side_effect=missing):
            with self.assertRaisesRegex(RuntimeError, "still lists historical attachments"):
                self.sync(assets)
        self.assertEqual(self.state.upload_attempts, 0)

        def already_removed(**kwargs):
            self.state.attachments[kwargs["release_id"]].clear()
            raise missing

        with mock.patch.object(sgr, "delete_attachment", side_effect=already_removed):
            self.sync(assets)
        self.assertEqual(self.state.upload_attempts, 1)

    def test_empty_assets_or_metadata_only_leave_historical_attachments_intact(self) -> None:
        self.seed_release(9, "v0.2.9", "app.apk")
        old_files = deepcopy(self.state.attachments[9])
        with self.assertRaises(RuntimeError):
            self.sync(self.make_assets())
        self.sync(None)

        self.assertEqual(self.state.attachments[9], old_files)
        self.assertEqual(self.state.upload_attempts, 0)
        self.assertFalse(any(method == "DELETE" for method, _, _ in self.state.requests))

    def test_create_new_release_and_upload_assets(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            notes = tmp_path / "v0.2.4.md"
            notes.write_text("# Release v0.2.4\n\nAll good.", encoding="utf-8")
            assets = tmp_path / "assets"
            assets.mkdir()
            (assets / "Kazumi-Plus-v0.2.4-android-tv.apk").write_bytes(b"apk-binary")
            (assets / "SHA256SUMS.txt").write_bytes(b"abc  file\n")

            with mock.patch.dict(os.environ, {"GITEE_TOKEN": self.token}, clear=False):
                result = sgr.sync_release(
                    owner="ZoomEnterprise",
                    repo="kazumi-plus",
                    tag="v0.2.4",
                    title="Kazumi Plus v0.2.4",
                    notes_file=notes,
                    body=None,
                    target_commitish="b9156851f4d2316d61c22b69ea799a7f569ed2e5",
                    prerelease=True,
                    assets_dir=assets,
                    api_base=self.api_base,
                )

            self.assertEqual(result.action, "created")
            self.assertEqual(
                result.uploaded_files,
                ["Kazumi-Plus-v0.2.4-android-tv.apk", "SHA256SUMS.txt"],
            )
            rel = self.state.releases[result.release_id]
            self.assertEqual(rel["tag_name"], "v0.2.4")
            self.assertEqual(
                rel["target_commitish"], "b9156851f4d2316d61c22b69ea799a7f569ed2e5"
            )
            self.assertTrue(rel["prerelease"])
            atts = {a["name"]: a["content"] for a in self.state.attachments[result.release_id]}
            self.assertEqual(atts["Kazumi-Plus-v0.2.4-android-tv.apk"], b"apk-binary")
            self.assertEqual(atts["SHA256SUMS.txt"], b"abc  file\n")

    def test_update_existing_release_replaces_same_name_attachment(self) -> None:
        self.state.releases[10] = {
            "id": 10,
            "tag_name": "v0.2.4",
            "name": "Old Title",
            "body": "Old body",
            "target_commitish": "oldsha",
            "prerelease": False,
        }
        self.state.attachments[10] = [
            {"id": 901, "name": "SHA256SUMS.txt", "size": 3, "content": b"old"},
            {"id": 902, "name": "keep-me.txt", "size": 4, "content": b"keep"},
        ]

        with tempfile.TemporaryDirectory() as tmp:
            assets = Path(tmp) / "assets"
            assets.mkdir()
            (assets / "SHA256SUMS.txt").write_bytes(b"new-checksums")

            with mock.patch.dict(os.environ, {"GITEE_TOKEN": self.token}, clear=False):
                result = sgr.sync_release(
                    owner="ZoomEnterprise",
                    repo="kazumi-plus",
                    tag="v0.2.4",
                    title="Kazumi Plus v0.2.4",
                    notes_file=None,
                    body="Updated notes",
                    target_commitish="newsha",
                    prerelease=False,
                    assets_dir=assets,
                    api_base=self.api_base,
                )

            self.assertEqual(result.action, "updated")
            self.assertEqual(result.release_id, 10)
            self.assertEqual(self.state.releases[10]["name"], "Kazumi Plus v0.2.4")
            self.assertEqual(self.state.releases[10]["body"], "Updated notes")
            patch_reqs = [r for r in self.state.requests if r[0] == "PATCH"]
            self.assertEqual(len(patch_reqs), 1)
            self.assertEqual(patch_reqs[0][2]["tag_name"], "v0.2.4")
            delete_reqs = [r for r in self.state.requests if r[0] == "DELETE"]
            self.assertEqual(len(delete_reqs), 1)
            self.assertEqual(delete_reqs[0][2]["file_id"], 901)
            atts = {a["name"]: a["content"] for a in self.state.attachments[10]}
            self.assertEqual(atts["SHA256SUMS.txt"], b"new-checksums")
            self.assertEqual(atts["keep-me.txt"], b"keep")

    def test_missing_token_fails_clearly(self) -> None:
        with mock.patch.dict(os.environ, {"GITEE_TOKEN": ""}, clear=False):
            with self.assertRaises(RuntimeError) as ctx:
                sgr.sync_release(
                    owner="ZoomEnterprise",
                    repo="kazumi-plus",
                    tag="v0.2.4",
                    title="Kazumi Plus v0.2.4",
                    notes_file=None,
                    body="notes",
                    target_commitish="sha",
                    prerelease=False,
                    assets_dir=None,
                    api_base=self.api_base,
                )
        self.assertIn("GITEE_TOKEN", str(ctx.exception))

    def test_server_500_redacts_token(self) -> None:
        self.state.force_500_with_token = True
        with mock.patch.dict(os.environ, {"GITEE_TOKEN": self.token}, clear=False):
            with self.assertRaises(sgr.GiteeApiError) as ctx:
                sgr.sync_release(
                    owner="ZoomEnterprise",
                    repo="kazumi-plus",
                    tag="v0.2.4",
                    title="Kazumi Plus v0.2.4",
                    notes_file=None,
                    body="notes",
                    target_commitish="sha",
                    prerelease=False,
                    assets_dir=None,
                    api_base=self.api_base,
                )
        msg = str(ctx.exception)
        self.assertNotIn(self.token, msg)
        self.assertIn("***", msg)

    def test_create_release_falls_back_to_tag_when_commit_sha_rejected(self) -> None:
        self.state.reject_non_tag_commitish = True
        with mock.patch.dict(os.environ, {"GITEE_TOKEN": self.token}, clear=False):
            result = sgr.sync_release(
                owner="ZoomEnterprise",
                repo="kazumi-plus",
                tag="v0.2.5",
                title="Kazumi Plus v0.2.5",
                notes_file=None,
                body="Release notes",
                target_commitish="0123456789abcdef0123456789abcdef01234567",
                prerelease=False,
                assets_dir=None,
                api_base=self.api_base,
            )

        self.assertEqual(result.action, "created")
        self.assertEqual(self.state.releases[result.release_id]["target_commitish"], "v0.2.5")
        post_reqs = [r for r in self.state.requests if r[0] == "POST"]
        self.assertEqual(len(post_reqs), 2)
        self.assertEqual(
            post_reqs[0][2]["target_commitish"],
            "0123456789abcdef0123456789abcdef01234567",
        )
        self.assertEqual(post_reqs[1][2]["target_commitish"], "v0.2.5")

    def test_upload_retries_on_transient_502_and_succeeds(self) -> None:
        self.state.upload_status_sequence = [502, 201]
        with tempfile.TemporaryDirectory() as tmp:
            assets = Path(tmp) / "assets"
            assets.mkdir()
            (assets / "SHA256SUMS.txt").write_bytes(b"ok\n")

            with (
                mock.patch.dict(os.environ, {"GITEE_TOKEN": self.token}, clear=False),
                mock.patch.object(sgr.time, "sleep") as sleep_mock,
            ):
                result = sgr.sync_release(
                    owner="ZoomEnterprise",
                    repo="kazumi-plus",
                    tag="v0.2.5",
                    title="Kazumi Plus v0.2.5",
                    notes_file=None,
                    body="Release notes",
                    target_commitish="v0.2.5",
                    prerelease=False,
                    assets_dir=assets,
                    api_base=self.api_base,
                )

        self.assertEqual(self.state.upload_attempts, 2)
        sleep_mock.assert_called_once_with(5)
        self.assertEqual(result.uploaded_files, ["SHA256SUMS.txt"])

    def test_upload_fails_fast_on_413_without_retrying(self) -> None:
        self.state.upload_status_sequence = [413]
        with tempfile.TemporaryDirectory() as tmp:
            assets = Path(tmp) / "assets"
            assets.mkdir()
            (assets / "too-big.dmg").write_bytes(b"huge")

            with (
                mock.patch.dict(os.environ, {"GITEE_TOKEN": self.token}, clear=False),
                mock.patch.object(sgr.time, "sleep") as sleep_mock,
            ):
                with self.assertRaises(sgr.GiteeApiError) as ctx:
                    sgr.sync_release(
                        owner="ZoomEnterprise",
                        repo="kazumi-plus",
                        tag="v0.2.5",
                        title="Kazumi Plus v0.2.5",
                        notes_file=None,
                        body="Release notes",
                        target_commitish="v0.2.5",
                        prerelease=False,
                        assets_dir=assets,
                        api_base=self.api_base,
                    )

        self.assertEqual(ctx.exception.status_code, 413)
        self.assertNotIn(self.token, str(ctx.exception))
        self.assertEqual(self.state.upload_attempts, 1)
        sleep_mock.assert_not_called()

    def test_uploads_manifest_and_priority_packages_before_other_assets(self) -> None:
        others = (
            "tiny.txt",
            "Kazumi-Plus-v0.2.10-windows-x64.zip",
            "Kazumi-Plus-v0.2.10-ios.ipa",
            "Kazumi-Plus-v0.2.10-macos.dmg",
            "Kazumi-Plus-v0.2.9-windows-x64-setup.exe",
        )
        assets = self.make_assets(*others)
        for size, name in enumerate(reversed(self.priority_assets), start=100):
            (assets / name).write_bytes(b"x" * size)

        self.sync(assets, max_workers=6)

        uploads = self.posted_files()
        names = tuple(upload["name"] for upload in uploads)
        self.assertEqual(names[:len(self.priority_assets)], self.priority_assets)
        self.assertCountEqual(names, self.priority_assets + others)
        for index, upload in enumerate(uploads):
            self.assertLessEqual(set(self.priority_assets[:index]), upload["attached_at_start"], upload["name"])

    def test_backfill_skips_matching_priority_assets_and_absent_package(self) -> None:
        manifest, installer, _, mobile = self.priority_assets
        self.seed_release(10, "v0.2.10", manifest, installer, mobile, mobile)
        duplicate_ids = [att["id"] for att in self.state.attachments[10] if att["name"] == mobile]
        assets = self.make_assets(manifest, installer, mobile, "tiny.txt")

        self.sync(assets, max_workers=6, skip_existing_same_size=True)

        self.assertEqual([upload["name"] for upload in self.posted_files()], [mobile, "tiny.txt"])
        deletes = [data["file_id"] for method, _, data in self.state.requests if method == "DELETE"]
        self.assertCountEqual(deletes, duplicate_ids)

    def test_priority_upload_failure_preserves_pending_attachments(self) -> None:
        names = self.priority_assets + ("tiny.txt",)
        assets = self.make_assets()
        for name in names:
            (assets / name).write_bytes(b"x")

        for index, failed in enumerate(self.priority_assets):
            with self.subTest(failed=failed):
                # All later files already exist with the wrong size and need replacement.
                self.seed_release(10, "v0.2.10", *names[index + 1:])
                self.state.requests.clear()
                self.state.upload_errors = {failed: 413}
                with self.assertRaises(sgr.GiteeApiError) as error:
                    self.sync(assets, max_workers=6, skip_existing_same_size=True)

                self.assertEqual(error.exception.status_code, 413)
                attempts = tuple(upload["name"] for upload in self.posted_files())
                self.assertEqual(attempts, names[:index + 1])
                self.assertFalse(any(method == "DELETE" for method, _, _ in self.state.requests))

    def test_skip_existing_same_size_and_canary_order(self) -> None:
        self.state.releases[20] = {
            "id": 20,
            "tag_name": "v0.2.5",
            "name": "Kazumi Plus v0.2.5",
            "body": "Notes",
            "target_commitish": "v0.2.5",
            "prerelease": False,
        }
        self.state.attachments[20] = [
            {"id": 910, "name": "medium.apk", "size": 200, "content": b"m" * 200},
        ]

        with tempfile.TemporaryDirectory() as tmp:
            assets = Path(tmp) / "assets"
            assets.mkdir()
            (assets / "tiny.txt").write_bytes(b"t" * 5)
            (assets / "medium.apk").write_bytes(b"m" * 200)
            (assets / "large.dmg").write_bytes(b"l" * 500)

            with mock.patch.dict(os.environ, {"GITEE_TOKEN": self.token}, clear=False):
                result = sgr.sync_release(
                    owner="ZoomEnterprise",
                    repo="kazumi-plus",
                    tag="v0.2.5",
                    title="Kazumi Plus v0.2.5",
                    notes_file=None,
                    body="Notes",
                    target_commitish="v0.2.5",
                    prerelease=False,
                    assets_dir=assets,
                    api_base=self.api_base,
                    max_workers=2,
                    skip_existing_same_size=True,
                )

        self.assertEqual(result.uploaded_files, ["large.dmg", "medium.apk", "tiny.txt"])
        post_files = [r[2]["name"] for r in self.state.requests if r[0] == "POST_FILE"]
        self.assertEqual(post_files[0], "tiny.txt")
        self.assertEqual(set(post_files), {"tiny.txt", "large.dmg"})
        self.assertEqual([r for r in self.state.requests if r[0] == "DELETE"], [])

    def test_check_missing_assets_file_exit_codes(self) -> None:
        self.state.page_limit = 1
        self.seed_release(29, "v0.2.4", "keep.zip")
        self.seed_release(30, "v0.2.5", "SHA256SUMS.txt")

        with tempfile.TemporaryDirectory() as tmp:
            expected = Path(tmp) / "expected.txt"
            expected.write_text("SHA256SUMS.txt\nKazumi-Plus-v0.2.5-macos.dmg\n", encoding="utf-8")

            with mock.patch.dict(os.environ, {"GITEE_TOKEN": self.token}, clear=False):
                rc_missing = sgr.main(
                    [
                        "--owner",
                        "ZoomEnterprise",
                        "--repo",
                        "kazumi-plus",
                        "--tag",
                        "v0.2.5",
                        "--check-missing-assets-file",
                        str(expected),
                        "--api-base",
                        self.api_base,
                    ]
                )
                self.assertEqual(rc_missing, 2)

                self.state.attachments[30].append(
                    {"id": 921, "name": "Kazumi-Plus-v0.2.5-macos.dmg", "size": 20, "content": b"x" * 20}
                )
                rc_ok = sgr.main(
                    [
                        "--owner",
                        "ZoomEnterprise",
                        "--repo",
                        "kazumi-plus",
                        "--tag",
                        "v0.2.5",
                        "--check-missing-assets-file",
                        str(expected),
                        "--api-base",
                        self.api_base,
                    ]
                )
                self.assertEqual(rc_ok, 0)

        self.assertEqual({method for method, _, _ in self.state.requests}, {"GET"})

    def test_cleanup_check_detects_history_even_when_current_assets_are_complete(self) -> None:
        self.seed_release(9, "v0.2.9", "old.apk")
        self.seed_release(10, "v0.2.10", "app.apk")
        expected = self.make_assets() / "expected.txt"
        expected.write_text("app.apk\n", encoding="utf-8")
        args = ["--owner", "owner", "--repo", "repo", "--api-base", self.api_base,
                "--tag", "v0.2.10", "--check-sync-needed-file", str(expected)]
        with mock.patch.dict(os.environ, {"GITEE_TOKEN": self.token}):
            self.assertEqual(sgr.main(args), 2)
            self.assertTrue(all(method == "GET" for method, _, _ in self.state.requests))
            self.state.attachments[9].clear()
            self.assertEqual(sgr.main(args), 0)

    def test_preview_and_final_each_replace_the_previous_set_of_attachments(self) -> None:
        self.seed_release(8, "nightly", "custom.zip")
        self.seed_release(9, "v0.2.9", "stable.apk")
        assets = self.make_assets("app.apk")
        with mock.patch.dict(os.environ, {"GITEE_TOKEN": self.token}):
            preview = sgr.sync_release(
                owner="owner", repo="repo", tag="v1.0.0-rc.1", title="Preview",
                notes_file=None, body="Notes", target_commitish="v1.0.0-rc.1",
                prerelease=True, assets_dir=assets, api_base=self.api_base,
            )
        self.assertEqual(preview.uploaded_files, ["app.apk"])
        self.assertFalse(self.state.attachments[9])
        self.sync(assets, tag="v0.2.9")
        self.assertEqual(self.state.attachments[preview.release_id][0]["name"], "app.apk")
        self.sync(assets, tag="v1.0.0")
        self.assertFalse(self.state.attachments[preview.release_id])
        self.assertEqual(self.state.attachments[8][0]["name"], "custom.zip")

    def test_newer_published_version_protects_mirror_even_before_it_is_synced(self) -> None:
        self.seed_release(8, "v0.2.8", "app.apk")
        self.seed_release(9, "v0.2.9")
        published = [[{"tag_name": "v0.2.9", "prerelease": False, "draft": False}],
                     [{"tag_name": "v0.2.10", "prerelease": False, "draft": False}]]
        args = ["--owner", "owner", "--repo", "repo", "--api-base", self.api_base,
                "--tag", "v0.2.9", "--target-commitish", "v0.2.9", "--github-repo", "owner/repo",
                "--assets-dir", str(self.make_assets("app.apk"))]
        with mock.patch.dict(os.environ, {"GITEE_TOKEN": self.token}), \
                mock.patch.object(sgr.subprocess, "check_output", return_value=json.dumps(published)) as gh:
            self.assertEqual(sgr.main(args), 0)
        gh.assert_called_once_with(
            ["gh", "api", "--paginate", "--slurp", "repos/owner/repo/releases?per_page=100"],
            text=True, encoding="utf-8",
        )
        self.assertEqual(len(self.state.attachments[8]), 1)
        self.assertFalse(self.state.attachments[9])
        self.assertFalse(any(method in ("DELETE", "POST_FILE") for method, _, _ in self.state.requests))

    def test_incomplete_download_cannot_prune_the_previous_release(self) -> None:
        self.seed_release(9, "v0.2.9", "old.apk")
        files = self.make_assets("SHA256SUMS.txt")
        upstream = {"v0.2.10": {"prerelease": False, "assets": [
            {"name": "SHA256SUMS.txt", "size": (files / "SHA256SUMS.txt").stat().st_size},
            {"name": "app.apk", "size": 100},
        ]}}
        with mock.patch.object(sgr, "published_github_releases", return_value=upstream), \
                mock.patch.dict(os.environ, {"GITEE_TOKEN": self.token}):
            with self.assertRaisesRegex(RuntimeError, "Staged files"):
                sgr.sync_release(owner="owner", repo="repo", tag="v0.2.10", title="New release",
                                 notes_file=None, body="Notes", target_commitish="v0.2.10", prerelease=False,
                                 assets_dir=files, github_repo="owner/repo", api_base=self.api_base)
        with self.assertRaisesRegex(RuntimeError, "Only the checksum manifest"):
            self.sync(files)
        self.assertTrue(all(method == "GET" for method, _, _ in self.state.requests))

    def test_withdrawn_newer_release_recovers_only_if_its_mirror_is_empty(self) -> None:
        self.seed_release(8, "v0.2.8", "old.apk")
        self.seed_release(10, "v0.2.10", "keep.apk")
        source = {"v0.2.9": {"prerelease": False, "assets": [{"name": "app.apk", "size": 7}]}}
        args = ["--owner", "owner", "--repo", "repo", "--api-base", self.api_base,
                "--tag", "v0.2.9", "--github-repo", "owner/repo", "--target-commitish", "v0.2.9",
                "--assets-dir", str(self.make_assets("app.apk"))]
        with mock.patch.dict(os.environ, {"GITEE_TOKEN": self.token}), \
                mock.patch.object(sgr, "published_github_releases", return_value=source):
            self.assertEqual(sgr.main(args), 1)
            self.assertTrue(all(method == "GET" for method, _, _ in self.state.requests))
            self.state.attachments[10].clear()
            self.assertEqual(sgr.main(args), 0)
        self.assertEqual(self.state.upload_attempts, 1)
        self.assertFalse(self.state.attachments[8])

    def test_check_flags_release_status_change_duplicate_or_wrong_size(self) -> None:
        self.seed_release(9, "v0.2.9", "app.apk")
        expected = self.make_assets() / "expected.txt"
        expected.write_text("app.apk", encoding="utf-8")
        source = {"v0.2.9": {"prerelease": False, "assets": [{"name": "app.apk", "size": 7}]}}
        args = ["--owner", "owner", "--repo", "repo", "--api-base", self.api_base,
                "--tag", "v0.2.9", "--github-repo", "owner/repo", "--check-sync-needed-file", str(expected)]
        with mock.patch.dict(os.environ, {"GITEE_TOKEN": self.token}), \
                mock.patch.object(sgr, "published_github_releases", return_value=source):
            self.assertEqual(sgr.main(args), 0)
            self.state.releases[9]["prerelease"] = True
            self.assertEqual(sgr.main(args), 2)
            self.state.releases[9]["prerelease"] = False
            self.state.attachments[9][0]["size"] = 1
            self.assertEqual(sgr.main(args), 2)
            self.state.attachments[9].append(dict(self.state.attachments[9][0], id=999, size=7))
            self.assertEqual(sgr.main(args), 2)
        self.assertTrue(all(method == "GET" for method, _, _ in self.state.requests))

    def test_release_selection_excludes_drafts_and_orders_prereleases_numerically(self) -> None:
        published = [[
            {"tag_name": "v1.0.0-rc.9", "prerelease": True, "draft": False},
            {"tag_name": "v1.0.0-rc.10", "prerelease": True, "draft": False},
            {"tag_name": "v9.0.0", "prerelease": False, "draft": True},
            {"tag_name": "nightly", "prerelease": False, "draft": False},
        ]]
        with mock.patch.object(sgr.subprocess, "check_output", return_value=json.dumps(published)):
            releases = sgr.published_github_releases("owner/repo")
        self.assertEqual(sgr.retained_asset_tag(releases), "v1.0.0-rc.10")
        releases["v0.9.0"] = False
        self.assertEqual(sgr.retained_asset_tag(releases), "v1.0.0-rc.10")
        releases["v1.0.0"] = False
        self.assertEqual(sgr.retained_asset_tag(releases), "v1.0.0")

    def test_parse_upload_metrics_and_failure_progress_diagnostic(self) -> None:
        body, status, summary = sgr._parse_upload_metrics(
            '{"ok":true}\n201\t1024\t51200\t2.500',
            self.token,
            "sample.bin",
            total_bytes=1024,
        )
        self.assertEqual(body, '{"ok":true}')
        self.assertEqual(status, 201)
        self.assertIn("uploaded 1024/1024 bytes (100.0%)", summary)
        self.assertIn("2.5s @ 50.0 KB/s", summary)

        with tempfile.TemporaryDirectory() as tmp:
            asset = Path(tmp) / "big.apk"
            asset.write_bytes(b"x" * 2097152)

            fake_proc = mock.Mock(
                returncode=28,
                stdout="\n000\t1048576\t1747.6\t600.0",
                stderr=f"curl: (28) Operation timed out token={self.token}",
            )
            with (
                mock.patch.object(sgr.subprocess, "run", return_value=fake_proc),
                mock.patch.object(sgr.time, "sleep"),
            ):
                with self.assertRaises(RuntimeError) as ctx:
                    sgr.upload_single_attachment(
                        curl_bin="curl",
                        upload_url="http://127.0.0.1/upload",
                        asset_path=asset,
                        token=self.token,
                    )

        msg = str(ctx.exception)
        self.assertIn("uploaded 1048576/2097152 bytes (50.0%)", msg)
        self.assertIn("600.0s", msg)
        self.assertNotIn(self.token, msg)
        self.assertIn("***", msg)

    def test_get_release_by_tag_treats_200_empty_payload_as_missing(self) -> None:
        for payload in (None, {}, []):
            with mock.patch.object(sgr, "api_request", return_value=payload):
                self.assertIsNone(
                    sgr.get_release_by_tag(
                        api_base="https://gitee.com/api/v5",
                        owner="owner",
                        repo="repo",
                        tag="v0.2.11",
                        token=self.token,
                    )
                )

        with mock.patch.object(
            sgr,
            "api_request",
            return_value={"id": 99, "tag_name": "v0.2.10"},
        ):
            with self.assertRaisesRegex(
                RuntimeError,
                "Invalid Gitee release identity for v0.2.11",
            ):
                sgr.get_release_by_tag(
                    api_base="https://gitee.com/api/v5",
                    owner="owner",
                    repo="repo",
                    tag="v0.2.11",
                    token=self.token,
                )


if __name__ == "__main__":
    unittest.main()
