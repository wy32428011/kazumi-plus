#!/usr/bin/env python3
"""Synchronize a GitHub Release (metadata and binary assets) to Gitee Releases."""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
import json
import os
from pathlib import Path
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request


DEFAULT_API_BASE = "https://gitee.com/api/v5"
USER_AGENT = "kazumi-plus-gitee-sync/1.0"
MIB_100 = 100 * 1024 * 1024
DEFAULT_MAX_TIME = 1800
DEFAULT_SPEED_LIMIT = 2048
DEFAULT_SPEED_TIME = 120
UPLOAD_RETRY_DELAYS = (5, 10)
NON_RETRYABLE_STATUS_CODES = frozenset({400, 401, 403, 404, 413, 422})


class GiteeApiError(RuntimeError):
    """Error returned by Gitee REST API with sanitized diagnostics."""

    def __init__(self, status_code: int, message: str, url: str) -> None:
        self.status_code = status_code
        self.url = url
        super().__init__(f"Gitee API {status_code} for {url}: {message}")


@dataclass(frozen=True)
class SyncResult:
    release_id: int
    action: str
    release_url: str
    uploaded_files: list[str]


def sanitize_text(text: str, token: str) -> str:
    """Redact the secret token from any diagnostic string."""
    if not token:
        return text
    return text.replace(token, "***")


def parse_bool(value: str) -> bool:
    normalized = value.strip().lower()
    if normalized in {"1", "true", "yes", "on"}:
        return True
    if normalized in {"0", "false", "no", "off", ""}:
        return False
    raise argparse.ArgumentTypeError(f"Invalid boolean value: {value!r}")


def _escape_curl_config(value: str) -> str:
    return value.replace("\\", "\\\\").replace('"', '\\"').replace("\r", "").replace("\n", "")


def api_request(
    method: str,
    url: str,
    token: str,
    payload: dict[str, object] | None = None,
) -> object:
    """Perform a JSON/REST request against Gitee API v5."""
    headers = {
        "Authorization": f"token {token}",
        "Accept": "application/json",
        "User-Agent": USER_AGENT,
    }
    data: bytes | None = None
    if payload is not None:
        headers["Content-Type"] = "application/json; charset=utf-8"
        data = json.dumps(payload, ensure_ascii=False).encode("utf-8")

    request = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            raw = response.read().decode("utf-8", errors="replace").strip()
            if not raw:
                return None
            return json.loads(raw)
    except urllib.error.HTTPError as exc:
        raw_err = exc.read().decode("utf-8", errors="replace").strip()
        safe_err = sanitize_text(raw_err or exc.reason or "HTTP error", token)
        raise GiteeApiError(exc.code, safe_err, url) from exc
    except urllib.error.URLError as exc:
        safe_reason = sanitize_text(str(exc.reason), token)
        raise RuntimeError(f"Network error requesting {url}: {safe_reason}") from exc


def resolve_release_body(title: str, notes_file: Path | None, body: str | None) -> str:
    """Resolve release notes from file or inline text, falling back to title."""
    content = ""
    if notes_file is not None:
        if not notes_file.is_file():
            raise FileNotFoundError(f"Release notes file not found: {notes_file}")
        content = notes_file.read_text(encoding="utf-8")
    elif body is not None:
        content = body
    if not content.strip():
        return title
    return content


def get_release_by_tag(
    *,
    api_base: str,
    owner: str,
    repo: str,
    tag: str,
    token: str,
) -> dict[str, object] | None:
    """Fetch a Gitee release by tag name, returning None when 404."""
    base = api_base.rstrip("/")
    encoded_tag = urllib.parse.quote(tag, safe="")
    tag_url = f"{base}/repos/{owner}/{repo}/releases/tags/{encoded_tag}"
    try:
        existing = api_request("GET", tag_url, token)
    except GiteeApiError as exc:
        if exc.status_code == 404:
            return None
        raise
    if isinstance(existing, dict) and isinstance(existing.get("id"), int):
        return existing
    return None


def upsert_release(
    *,
    api_base: str,
    owner: str,
    repo: str,
    tag: str,
    title: str,
    body: str,
    target_commitish: str,
    prerelease: bool,
    token: str,
) -> tuple[int, str]:
    """Create or update the Gitee Release for the given tag."""
    base = api_base.rstrip("/")
    releases_url = f"{base}/repos/{owner}/{repo}/releases"
    existing = get_release_by_tag(
        api_base=api_base,
        owner=owner,
        repo=repo,
        tag=tag,
        token=token,
    )

    if existing is not None:
        release_id = int(existing["id"])
        patch_url = f"{releases_url}/{release_id}"
        patch_payload: dict[str, object] = {
            "access_token": token,
            "tag_name": tag,
            "name": title,
            "body": body,
            "prerelease": prerelease,
        }
        updated = api_request("PATCH", patch_url, token, patch_payload)
        if isinstance(updated, dict) and isinstance(updated.get("id"), int):
            release_id = updated["id"]
        return release_id, "updated"

    create_payload: dict[str, object] = {
        "access_token": token,
        "tag_name": tag,
        "name": title,
        "body": body,
        "target_commitish": target_commitish,
        "prerelease": prerelease,
    }
    try:
        created = api_request("POST", releases_url, token, create_payload)
    except GiteeApiError as exc:
        if exc.status_code in {400, 404, 422} and target_commitish != tag:
            fallback_payload = dict(create_payload)
            fallback_payload["target_commitish"] = tag
            created = api_request("POST", releases_url, token, fallback_payload)
        else:
            raise
    if not isinstance(created, dict) or not isinstance(created.get("id"), int):
        raise RuntimeError(f"Unexpected Gitee create release response: {created!r}")
    return created["id"], "created"


def list_attachments(
    *,
    api_base: str,
    owner: str,
    repo: str,
    release_id: int,
    token: str,
) -> list[dict[str, object]]:
    base = api_base.rstrip("/")
    url = f"{base}/repos/{owner}/{repo}/releases/{release_id}/attach_files?per_page=100"
    data = api_request("GET", url, token)
    if data is None:
        return []
    if not isinstance(data, list):
        raise RuntimeError(f"Unexpected attach_files response: {data!r}")
    return [item for item in data if isinstance(item, dict)]


def delete_attachment(
    *,
    api_base: str,
    owner: str,
    repo: str,
    release_id: int,
    file_id: int,
    token: str,
) -> None:
    base = api_base.rstrip("/")
    url = f"{base}/repos/{owner}/{repo}/releases/{release_id}/attach_files/{file_id}"
    api_request("DELETE", url, token)


def _format_transfer_progress(
    metrics_raw: str,
    total_bytes: int,
) -> tuple[int | None, str]:
    parts = [part.strip() for part in metrics_raw.split("\t")]
    status_raw = parts[0] if parts else ""
    status_code = int(status_raw) if status_raw.isdigit() else None

    if len(parts) >= 4:
        try:
            uploaded_bytes = int(float(parts[1]))
            speed_kbps = float(parts[2]) / 1024.0
            elapsed_s = float(parts[3])
            pct = (uploaded_bytes / total_bytes * 100.0) if total_bytes > 0 else 100.0
            return (
                status_code,
                f"uploaded {uploaded_bytes}/{total_bytes} bytes ({pct:.1f}%), "
                f"{elapsed_s:.1f}s @ {speed_kbps:.1f} KB/s",
            )
        except ValueError:
            return status_code, ""

    if len(parts) >= 3:
        try:
            speed_kbps = float(parts[1]) / 1024.0
            elapsed_s = float(parts[2])
            return status_code, f"{elapsed_s:.1f}s @ {speed_kbps:.1f} KB/s"
        except ValueError:
            return status_code, ""

    return status_code, ""


def _parse_upload_metrics(
    stdout: str,
    token: str,
    asset_name: str,
    total_bytes: int = 0,
) -> tuple[str, int, str]:
    lines = stdout.rstrip("\r\n").rsplit("\n", 1)
    if len(lines) == 2:
        resp_body, metrics_raw = lines[0], lines[1].strip()
    else:
        resp_body, metrics_raw = "", lines[0].strip() if lines else ""

    status_code, metrics_summary = _format_transfer_progress(metrics_raw, total_bytes)
    if status_code is None:
        raise RuntimeError(
            f"Unable to parse HTTP status uploading {asset_name}: {sanitize_text(stdout, token)}"
        )
    return resp_body, status_code, metrics_summary


def upload_single_attachment(
    *,
    curl_bin: str,
    upload_url: str,
    asset_path: Path,
    token: str,
    max_time: int = DEFAULT_MAX_TIME,
    speed_limit: int = DEFAULT_SPEED_LIMIT,
    speed_time: int = DEFAULT_SPEED_TIME,
) -> None:
    escaped = _escape_curl_config(token)
    curl_config = (
        f'header = "Authorization: token {escaped}"\n'
        f'form = "access_token={escaped}"\n'
    )
    total_bytes = asset_path.stat().st_size
    cmd = [
        curl_bin,
        "--http1.1",
        "--silent",
        "--show-error",
        "--connect-timeout",
        "30",
        "--speed-limit",
        str(speed_limit),
        "--speed-time",
        str(speed_time),
        "--max-time",
        str(max_time),
        "-X",
        "POST",
        "-H",
        "Expect:",
        "--config",
        "-",
        "-F",
        f"file=@{asset_path};filename={asset_path.name}",
        "-w",
        "\n%{http_code}\t%{size_upload}\t%{speed_upload}\t%{time_total}",
        upload_url,
    ]

    max_attempts = len(UPLOAD_RETRY_DELAYS) + 1
    for attempt in range(1, max_attempts + 1):
        proc = subprocess.run(
            cmd,
            input=curl_config,
            text=True,
            capture_output=True,
            encoding="utf-8",
            errors="replace",
            check=False,
        )
        stdout = proc.stdout or ""
        stderr = proc.stderr or ""

        if proc.returncode != 0:
            lines = stdout.rstrip("\r\n").rsplit("\n", 1)
            metrics_raw = lines[-1].strip() if lines else ""
            _, progress_summary = _format_transfer_progress(metrics_raw, total_bytes)
            detail = sanitize_text(stderr.strip() or stdout.strip(), token)
            progress_note = f" [{progress_summary}]" if progress_summary else ""
            err: Exception = RuntimeError(
                f"curl failed uploading {asset_path.name} (exit {proc.returncode}){progress_note}: {detail}"
            )
            retryable = True
        else:
            resp_body, status_code, metrics_summary = _parse_upload_metrics(
                stdout, token, asset_path.name, total_bytes
            )
            if 200 <= status_code < 300:
                suffix = f" ({metrics_summary})" if metrics_summary else ""
                print(f"Uploaded {asset_path.name}{suffix}", flush=True)
                return

            err = GiteeApiError(
                status_code,
                sanitize_text(resp_body.strip() or "Upload failed", token),
                upload_url,
            )
            if status_code in NON_RETRYABLE_STATUS_CODES:
                raise err
            retryable = status_code in {408, 429} or status_code >= 500

        if not retryable or attempt >= max_attempts:
            raise err

        delay = UPLOAD_RETRY_DELAYS[attempt - 1]
        print(
            f"Attempt {attempt}/{max_attempts} failed for {asset_path.name}: {err}. "
            f"Retrying in {delay}s...",
            file=sys.stderr,
            flush=True,
        )
        time.sleep(delay)


def sync_assets(
    *,
    api_base: str,
    owner: str,
    repo: str,
    release_id: int,
    assets_dir: Path,
    token: str,
    curl_bin: str,
    max_workers: int = 3,
    skip_existing_same_size: bool = False,
    max_time: int = DEFAULT_MAX_TIME,
) -> list[str]:
    if not assets_dir.is_dir():
        raise FileNotFoundError(f"Assets directory not found: {assets_dir}")

    local_files = sorted(
        (p for p in assets_dir.iterdir() if p.is_file()),
        key=lambda p: (p.stat().st_size, p.name),
    )
    if not local_files:
        raise RuntimeError(f"No asset files found in {assets_dir}")

    existing = list_attachments(
        api_base=api_base,
        owner=owner,
        repo=repo,
        release_id=release_id,
        token=token,
    )
    existing_by_name: dict[str, list[tuple[int, int | None]]] = {}
    for item in existing:
        name = item.get("name")
        file_id = item.get("id")
        size = item.get("size")
        if isinstance(name, str) and isinstance(file_id, int):
            existing_by_name.setdefault(name, []).append(
                (file_id, size if isinstance(size, int) else None)
            )

    base = api_base.rstrip("/")
    upload_url = f"{base}/repos/{owner}/{repo}/releases/{release_id}/attach_files"

    synced_names: list[str] = []
    to_upload: list[Path] = []
    for asset_path in local_files:
        local_size = asset_path.stat().st_size
        existing_entries = existing_by_name.get(asset_path.name, [])
        if (
            skip_existing_same_size
            and len(existing_entries) == 1
            and existing_entries[0][1] == local_size
        ):
            print(
                f"Skipping {asset_path.name} (already exists on Gitee with {local_size} bytes)",
                flush=True,
            )
            synced_names.append(asset_path.name)
            continue
        to_upload.append(asset_path)

    def _prepare_and_upload(asset_path: Path) -> str:
        for old_id, _ in existing_by_name.get(asset_path.name, []):
            print(
                f"Removing existing attachment {asset_path.name} (id={old_id})...",
                flush=True,
            )
            delete_attachment(
                api_base=api_base,
                owner=owner,
                repo=repo,
                release_id=release_id,
                file_id=old_id,
                token=token,
            )

        size_bytes = asset_path.stat().st_size
        if size_bytes > MIB_100:
            print(
                f"Warning: {asset_path.name} is {size_bytes / (1024 * 1024):.2f} MiB, "
                "which exceeds 100 MiB and may be rejected by Gitee free plans.",
                file=sys.stderr,
                flush=True,
            )

        print(f"Uploading {asset_path.name} ({size_bytes} bytes)...", flush=True)
        upload_single_attachment(
            curl_bin=curl_bin,
            upload_url=upload_url,
            asset_path=asset_path,
            token=token,
            max_time=max_time,
        )
        return asset_path.name

    if to_upload:
        # Upload the smallest asset first as a quick probe before fanning out.
        synced_names.append(_prepare_and_upload(to_upload[0]))
        remaining = to_upload[1:]
        if remaining:
            worker_count = max(1, min(max_workers, len(remaining)))
            if worker_count == 1:
                for asset_path in remaining:
                    synced_names.append(_prepare_and_upload(asset_path))
            else:
                with ThreadPoolExecutor(max_workers=worker_count) as executor:
                    futures = [
                        executor.submit(_prepare_and_upload, asset_path)
                        for asset_path in remaining
                    ]
                    for future in futures:
                        synced_names.append(future.result())

    verified = list_attachments(
        api_base=api_base,
        owner=owner,
        repo=repo,
        release_id=release_id,
        token=token,
    )
    remote_names = {
        item.get("name") for item in verified if isinstance(item.get("name"), str)
    }
    missing = [name for name in synced_names if name not in remote_names]
    if missing:
        raise RuntimeError(
            f"Uploaded files missing after verification on Gitee: {', '.join(missing)}"
        )

    return sorted(synced_names)


def check_missing_assets(
    *,
    api_base: str,
    owner: str,
    repo: str,
    tag: str,
    expected_names: list[str],
    token: str,
) -> list[str]:
    """Return expected asset filenames missing from the Gitee release."""
    existing = get_release_by_tag(
        api_base=api_base,
        owner=owner,
        repo=repo,
        tag=tag,
        token=token,
    )
    if existing is None:
        return list(expected_names)

    release_id = int(existing["id"])
    attachments = list_attachments(
        api_base=api_base,
        owner=owner,
        repo=repo,
        release_id=release_id,
        token=token,
    )
    remote_names = {
        item.get("name") for item in attachments if isinstance(item.get("name"), str)
    }
    return [name for name in expected_names if name not in remote_names]


def sync_release(
    *,
    owner: str,
    repo: str,
    tag: str,
    title: str,
    notes_file: Path | None,
    body: str | None,
    target_commitish: str,
    prerelease: bool,
    assets_dir: Path | None,
    token_env: str = "GITEE_TOKEN",
    api_base: str = DEFAULT_API_BASE,
    curl_bin: str = "curl",
    max_workers: int = 3,
    skip_existing_same_size: bool = False,
    max_time: int = DEFAULT_MAX_TIME,
) -> SyncResult:
    token = os.environ.get(token_env, "").strip()
    if not token:
        raise RuntimeError(
            f"Environment variable {token_env} is empty or not set. "
            "Configure GITEE_TOKEN with Gitee personal access token (projects scope)."
        )

    resolved_body = resolve_release_body(title, notes_file, body)
    release_id, action = upsert_release(
        api_base=api_base,
        owner=owner,
        repo=repo,
        tag=tag,
        title=title,
        body=resolved_body,
        target_commitish=target_commitish,
        prerelease=prerelease,
        token=token,
    )
    print(f"Gitee release {action}: id={release_id}, tag={tag}", flush=True)

    uploaded_files: list[str] = []
    if assets_dir is not None:
        uploaded_files = sync_assets(
            api_base=api_base,
            owner=owner,
            repo=repo,
            release_id=release_id,
            assets_dir=assets_dir,
            token=token,
            curl_bin=curl_bin,
            max_workers=max_workers,
            skip_existing_same_size=skip_existing_same_size,
            max_time=max_time,
        )

    release_url = f"https://gitee.com/{owner}/{repo}/releases/tag/{tag}"
    return SyncResult(
        release_id=release_id,
        action=action,
        release_url=release_url,
        uploaded_files=uploaded_files,
    )


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Synchronize a release and its assets to Gitee Releases (API v5)."
    )
    parser.add_argument("--owner", required=True, help="Gitee repository owner/org.")
    parser.add_argument("--repo", required=True, help="Gitee repository name.")
    parser.add_argument("--tag", required=True, help="Git tag name (e.g. v0.2.5).")
    parser.add_argument(
        "--title",
        default=None,
        help="Release title (defaults to 'Kazumi Plus <tag>').",
    )
    parser.add_argument(
        "--notes-file",
        type=Path,
        default=None,
        help="Path to UTF-8 markdown file containing release notes.",
    )
    parser.add_argument(
        "--body",
        default=None,
        help="Inline release notes text (ignored if --notes-file is given).",
    )
    parser.add_argument(
        "--target-commitish",
        default=None,
        help="Commit SHA or branch targeted by the tag (required unless checking missing assets).",
    )
    parser.add_argument(
        "--prerelease",
        type=parse_bool,
        default=False,
        help="Whether the release is a prerelease ('true' or 'false').",
    )
    parser.add_argument(
        "--assets-dir",
        type=Path,
        default=None,
        help="Directory containing release assets to upload.",
    )
    parser.add_argument(
        "--max-workers",
        type=int,
        default=3,
        help="Maximum parallel asset uploads after the initial canary file (default: 3).",
    )
    parser.add_argument(
        "--max-time",
        type=int,
        default=DEFAULT_MAX_TIME,
        help=f"Maximum seconds allowed per curl upload attempt (default: {DEFAULT_MAX_TIME}).",
    )
    parser.add_argument(
        "--skip-existing-same-size",
        action="store_true",
        help="Skip uploading an asset if Gitee already has it with the exact same byte size.",
    )
    parser.add_argument(
        "--check-missing-assets-file",
        type=Path,
        default=None,
        help="Check whether all filenames listed in this file exist on Gitee (exits 0 if complete, 2 if missing, 1 on error).",
    )
    parser.add_argument(
        "--token-env",
        default="GITEE_TOKEN",
        help="Name of the environment variable holding the Gitee token.",
    )
    parser.add_argument(
        "--api-base",
        default=DEFAULT_API_BASE,
        help=f"Gitee API v5 base URL (default: {DEFAULT_API_BASE}).",
    )
    parser.add_argument(
        "--curl-bin",
        default="curl",
        help="Path or name of curl binary used for multipart asset uploads.",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)

    if args.check_missing_assets_file is not None:
        try:
            token = os.environ.get(args.token_env, "").strip()
            if not token:
                raise RuntimeError(
                    f"Environment variable {args.token_env} is empty or not set."
                )
            if not args.check_missing_assets_file.is_file():
                raise FileNotFoundError(
                    f"Expected assets file not found: {args.check_missing_assets_file}"
                )
            expected_names = [
                line.strip()
                for line in args.check_missing_assets_file.read_text(encoding="utf-8").splitlines()
                if line.strip()
            ]
            missing = check_missing_assets(
                api_base=args.api_base,
                owner=args.owner,
                repo=args.repo,
                tag=args.tag,
                expected_names=expected_names,
                token=token,
            )
            if missing:
                print(
                    f"Missing {len(missing)} Gitee asset(s) for {args.tag}: {', '.join(missing)}",
                    flush=True,
                )
                return 2
            print(
                f"All {len(expected_names)} Gitee asset(s) already present for {args.tag}.",
                flush=True,
            )
            return 0
        except Exception as exc:
            print(f"Error: {exc}", file=sys.stderr, flush=True)
            return 1

    if not args.target_commitish:
        parser.error("--target-commitish is required when syncing a release.")

    title = args.title or f"Kazumi Plus {args.tag}"

    try:
        result = sync_release(
            owner=args.owner,
            repo=args.repo,
            tag=args.tag,
            title=title,
            notes_file=args.notes_file,
            body=args.body,
            target_commitish=args.target_commitish,
            prerelease=args.prerelease,
            assets_dir=args.assets_dir,
            token_env=args.token_env,
            api_base=args.api_base,
            curl_bin=args.curl_bin,
            max_workers=args.max_workers,
            skip_existing_same_size=args.skip_existing_same_size,
            max_time=args.max_time,
        )
    except Exception as exc:
        print(f"Error: {exc}", file=sys.stderr, flush=True)
        return 1

    print(
        f"Successfully {result.action} Gitee release id={result.release_id}: "
        f"{result.release_url} ({len(result.uploaded_files)} assets synced)",
        flush=True,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
