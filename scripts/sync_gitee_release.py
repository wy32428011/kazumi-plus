#!/usr/bin/env python3
"""Synchronize a GitHub Release (metadata and binary assets) to Gitee Releases."""

from __future__ import annotations

import argparse
from collections.abc import Iterable
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request


DEFAULT_API_BASE = "https://gitee.com/api/v5"
USER_AGENT = "kazumi-plus-gitee-sync/1.0"
MIB_100 = 100 * 1024 * 1024
DEFAULT_MAX_TIME = 900
DEFAULT_SPEED_LIMIT = 32768
DEFAULT_SPEED_TIME = 60
INVENTORY_READ_RETRY_DELAYS = (5, 10)
UPLOAD_RETRY_DELAYS = (5, 10, 15, 20)
NON_RETRYABLE_STATUS_CODES = frozenset({400, 401, 403, 404, 413, 422})


class GiteeApiError(RuntimeError):
    """Error returned by Gitee REST API with sanitized diagnostics."""

    def __init__(self, status_code: int, message: str, url: str) -> None:
        self.status_code = status_code
        self.url = url
        super().__init__(f"Gitee API {status_code} for {url}: {message}")


class GiteeRequestTimeout(RuntimeError):
    """The transport timed out before receiving a complete Gitee response."""


@dataclass(frozen=True)
class SyncResult:
    release_id: int | None
    action: str
    release_url: str
    uploaded_files: list[str]
    retained_tag: str
    removed_files: int = 0


@dataclass(frozen=True)
class RetentionPlan:
    retained_tag: str
    historical: dict[int, str]
    expected_sizes: dict[str, int] | None = None
    needs_metadata_update: bool = False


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
    *, response_headers: dict[str, str] | None = None,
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
            if response_headers is not None:
                response_headers.update((k.lower(), v) for k, v in response.headers.items())
            raw = response.read().decode("utf-8", errors="replace").strip()
            if not raw:
                return None
            return json.loads(raw)
    except urllib.error.HTTPError as exc:
        raw_err = exc.read().decode("utf-8", errors="replace").strip()
        safe_err = sanitize_text(raw_err or exc.reason or "HTTP error", token)
        raise GiteeApiError(exc.code, safe_err, url) from exc
    except (urllib.error.URLError, TimeoutError) as exc:
        # urlopen wraps connection/handshake timeouts; response.read can raise one directly.
        reason = exc.reason if isinstance(exc, urllib.error.URLError) else exc
        message = sanitize_text(f"Network error requesting {url}: {reason}", token)
        if isinstance(reason, TimeoutError):
            raise GiteeRequestTimeout(message) from exc
        raise RuntimeError(message) from exc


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
    if existing is None or existing == {} or existing == []:
        return None
    if (not isinstance(existing, dict) or type(existing.get("id")) is not int
            or existing["id"] <= 0 or existing.get("tag_name") != tag):
        raise RuntimeError(f"Invalid Gitee release identity for {tag}")
    return existing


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
    existing_id: int | None,
) -> tuple[int, str]:
    """Create or update the Gitee Release for the given tag."""
    base = api_base.rstrip("/")
    releases_url = f"{base}/repos/{owner}/{repo}/releases"

    if existing_id is not None:
        release_id = existing_id
        patch_url = f"{releases_url}/{release_id}"
        patch_payload: dict[str, object] = {
            "access_token": token,
            "tag_name": tag,
            "name": title,
            "body": body,
            "prerelease": prerelease,
        }
        updated = api_request("PATCH", patch_url, token, patch_payload)
        if updated is not None and (not isinstance(updated, dict) or updated.get("id") != release_id):
            raise RuntimeError(f"Gitee returned a different release after updating {tag}")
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
    if (not isinstance(created, dict) or type(created.get("id")) is not int
            or created["id"] <= 0 or created.get("tag_name") != tag):
        raise RuntimeError(f"Invalid Gitee release identity after creating {tag}")
    return created["id"], "created"


def _read_inventory_page(url: str, token: str) -> tuple[object, dict[str, str]]:
    """Retry the page GET, not the surrounding cleanup or upload operation."""
    delays = iter(INVENTORY_READ_RETRY_DELAYS)
    while True:
        # A timed-out body can already have supplied stale pagination headers.
        headers: dict[str, str] = {}
        try:
            batch = api_request("GET", url, token, response_headers=headers)
            return batch, headers
        except GiteeRequestTimeout as exc:
            delay = next(delays, None)
            if delay is None:
                raise
            print(
                f"{exc}. Retrying the same inventory page in {delay}s...",
                file=sys.stderr, flush=True,
            )
            time.sleep(delay)


def list_pages(url: str, token: str) -> list[dict[str, object]]:
    """Snapshot every page before deleting anything; never treat a broken page as empty."""
    items: list[dict[str, object]] = []
    seen_ids: set[int] = set()
    page = 1
    while True:
        batch, headers = _read_inventory_page(f"{url}?page={page}&per_page=100&direction=asc", token)
        if not isinstance(batch, list):
            raise RuntimeError(f"Expected a list from {url} on page {page}")
        for item in batch:
            item_id = item.get("id") if isinstance(item, dict) else None
            if type(item_id) is not int or item_id <= 0 or item_id in seen_ids:
                raise RuntimeError(f"Invalid or repeated ID from {url} on page {page}")
            seen_ids.add(item_id)
            items.append(item)
        last_page = int(headers["total_page"]) if "total_page" in headers else None
        if not batch or last_page == page:
            if last_page is not None and page < last_page:
                raise RuntimeError(f"Empty intermediate page from {url}")
            if "total_count" in headers and len(items) != int(headers["total_count"]):
                raise RuntimeError(f"Incomplete paginated inventory from {url}")
            return items
        page += 1


def version_key(tag: str) -> tuple | None:
    """Order project tags numerically, including SemVer prerelease identifiers."""
    match = re.fullmatch(
        r"v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)"
        r"(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?", tag,
    )
    if not match:
        return None
    major, minor, patch, suffix = match.groups()
    identifiers = []
    for part in suffix.split(".") if suffix else ():
        if part.isdigit() and len(part) > 1 and part.startswith("0"):
            return None
        identifiers.append((0, int(part)) if part.isdigit() else (1, part))
    return int(major), int(minor), int(patch), suffix is None, tuple(identifiers)


def published_github_releases(repository: str) -> dict[str, dict]:
    """Return published releases keyed by tag, including their source asset inventory."""
    raw = subprocess.check_output(
        ["gh", "api", "--paginate", "--slurp", f"repos/{repository}/releases?per_page=100"],
        text=True, encoding="utf-8",
    )
    published = {}
    for page in json.loads(raw):
        for row in page:
            if type(row["draft"]) is not bool or type(row["prerelease"]) is not bool:
                raise ValueError("Invalid GitHub release status")
            if not row["draft"]:
                published[row["tag_name"]] = row
    return published


def retained_asset_tag(tags: Iterable[str]) -> str | None:
    """Keep one published version, including prereleases supported by the release workflow."""
    candidates = []
    for tag in tags:
        version = version_key(tag)
        if version is not None:
            candidates.append((version, tag))
    return max(candidates)[1] if candidates else None


def attachment_retention_plan(
    *, api_base: str, owner: str, repo: str, token: str, tag: str,
    prerelease: bool, github_repo: str | None,
) -> RetentionPlan:
    target_version = version_key(tag)
    if target_version is None:
        raise ValueError(f"Cannot determine release order for {tag!r}; expected vMAJOR.MINOR.PATCH")
    url = f"{api_base.rstrip('/')}/repos/{owner}/{repo}/releases"
    releases = list_pages(url, token)
    mirrored = {}
    for release in releases:
        name = release.get("tag_name")
        if not isinstance(name, str) or not name or name in mirrored:
            raise RuntimeError("Invalid or duplicate tag in Gitee release list")
        mirrored[name] = release

    # A queued backfill can be stale even before the newer release reaches Gitee.
    # --latest is mutable on GitHub, so compare published tags, excluding drafts.
    published = published_github_releases(github_repo) if github_repo else None
    if published is not None:
        if tag not in published or published[tag]["prerelease"] != prerelease:
            raise RuntimeError(f"Could not confirm published GitHub Release {tag} and its release status")
        retained = retained_asset_tag(published)
    else:
        retained = retained_asset_tag({*mirrored, tag})
    if retained is None:
        raise RuntimeError("Cannot identify the release to retain")
    if retained != tag:
        return RetentionPlan(retained, {})

    target = mirrored.get(tag)
    needs_metadata_update = target is None or target.get("prerelease") != prerelease
    historical = {}
    newer_empty_release = False
    for name, release in mirrored.items():
        version = version_key(name)
        if version is None or name == tag:
            continue
        if version < target_version:
            historical[release["id"]] = name
        else:
            # A release was withdrawn on GitHub. Preserve a newer populated mirror;
            # an empty record from an interrupted sync must not block recovery.
            if list_attachments(api_base=api_base, owner=owner, repo=repo,
                                release_id=release["id"], token=token):
                raise RuntimeError(f"Newer Gitee release {name} still has attachments; refusing to roll back to {tag}")
            newer_empty_release = True
    if newer_empty_release and not needs_metadata_update:
        latest = api_request("GET", f"{url}/latest", token)
        if not isinstance(latest, dict) or not isinstance(latest.get("tag_name"), str):
            raise RuntimeError("Invalid latest Gitee release metadata")
        needs_metadata_update = latest["tag_name"] != tag

    sizes = None
    if published is not None:
        sizes = {}
        for asset in published[tag]["assets"]:
            name, size = asset["name"], asset["size"]
            if not isinstance(name, str) or not name or type(size) is not int or size < 0 or name in sizes:
                raise ValueError(f"Invalid GitHub attachment inventory for {tag}")
            sizes[name] = size
    return RetentionPlan(retained, historical, sizes, needs_metadata_update)


def list_attachments(
    *,
    api_base: str,
    owner: str,
    repo: str,
    release_id: int,
    token: str,
) -> list[dict[str, object]]:
    base = api_base.rstrip("/")
    url = f"{base}/repos/{owner}/{repo}/releases/{release_id}/attach_files"
    # Release.assets also includes Gitee's generated source archives. Only the
    # dedicated attach_files endpoint identifies user-uploaded files for DELETE.
    attachments = list_pages(url, token)
    if any(not isinstance(item.get("name"), str) or not item["name"] for item in attachments):
        raise RuntimeError(f"Invalid attachment name for Gitee release {release_id}")
    return attachments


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


def prune_historical_attachments(
    *, api_base: str, owner: str, repo: str, token: str, historical: dict[int, str],
    target_id: int | None,
) -> int:
    if target_id is not None and target_id in historical:
        raise RuntimeError("Release ID conflict: target release also listed as historical")
    # Resolve the complete deletion set first, including later releases/pages.
    # A malformed or inaccessible list must fail before the first DELETE.
    pending = {
        release_id: list_attachments(
            api_base=api_base, owner=owner, repo=repo, release_id=release_id, token=token,
        )
        for release_id in historical
    }
    removed = 0
    for release_id, attachments in pending.items():
        if not attachments:
            continue
        tag = historical[release_id]
        for item in attachments:
            print(f"Removing historical attachment {tag}/{item['name']} (id={item['id']})", flush=True)
            try:
                delete_attachment(
                    api_base=api_base, owner=owner, repo=repo, token=token,
                    release_id=release_id, file_id=item["id"],
                )
                removed += 1
            except GiteeApiError as exc:
                if exc.status_code != 404:
                    raise
        if list_attachments(api_base=api_base, owner=owner, repo=repo, release_id=release_id, token=token):
            raise RuntimeError(f"Gitee still lists historical attachments for {tag}; stopping before upload")
    return removed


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


def collect_asset_files(assets_dir: Path) -> list[Path]:
    if not assets_dir.is_dir():
        raise FileNotFoundError(f"Assets directory not found: {assets_dir}")
    files = sorted(
        (p for p in assets_dir.iterdir() if p.is_file()),
        key=lambda p: (p.stat().st_size, p.name),
    )
    if not files:
        raise RuntimeError(f"No asset files found in {assets_dir}")
    return files


def mismatched_files(attachments: list[dict[str, object]], expected_sizes: dict[str, int]) -> list[str]:
    sizes_by_name = {}
    for item in attachments:
        sizes_by_name.setdefault(item["name"], []).append(item.get("size"))
    return [name for name, size in expected_sizes.items() if sizes_by_name.get(name) != [size]]


def sync_assets(
    *,
    api_base: str,
    owner: str,
    repo: str,
    tag: str,
    release_id: int,
    local_files: list[Path],
    existing: list[dict[str, object]],
    token: str,
    curl_bin: str,
    max_workers: int = 6,
    skip_existing_same_size: bool = False,
    max_time: int = DEFAULT_MAX_TIME,
) -> list[str]:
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
    pending: dict[str, Path] = {}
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
        pending[asset_path.name] = asset_path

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

    # Wait for each priority upload: queuing them first in a pool still lets
    # other packages take bandwidth or become available before the installers.
    prefix = f"Kazumi-Plus-{tag}"
    priority_names = (
        "SHA256SUMS.txt",
        f"{prefix}-windows-x64-setup.exe",
        f"{prefix}-android-tv.apk",
        f"{prefix}-android-mobile-arm64.apk",
    )
    serial_uploads = [pending.pop(name) for name in priority_names if name in pending]
    remaining = list(pending.values())
    if not serial_uploads and remaining:
        # No priority file to probe with; keep the smallest-file canary.
        serial_uploads.append(remaining.pop(0))
    for asset_path in serial_uploads:
        synced_names.append(_prepare_and_upload(asset_path))

    worker_count = min(max_workers, len(remaining))
    if worker_count > 1:
        with ThreadPoolExecutor(max_workers=worker_count) as executor:
            futures = [executor.submit(_prepare_and_upload, path) for path in remaining]
            synced_names.extend(future.result() for future in futures)
    else:
        for asset_path in remaining:
            synced_names.append(_prepare_and_upload(asset_path))

    verified = list_attachments(
        api_base=api_base,
        owner=owner,
        repo=repo,
        release_id=release_id,
        token=token,
    )
    mismatched = mismatched_files(verified, {path.name: path.stat().st_size for path in local_files})
    if mismatched:
        raise RuntimeError(f"Gitee attachment verification failed for: {', '.join(mismatched)}")

    return sorted(synced_names)


def check_missing_assets(
    *,
    api_base: str,
    owner: str,
    repo: str,
    tag: str,
    expected_names: list[str],
    token: str,
    expected_sizes: dict[str, int] | None = None,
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
    if expected_sizes is not None:
        return mismatched_files(attachments, expected_sizes)
    remote_names = {item["name"] for item in attachments}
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
    max_workers: int = 6,
    skip_existing_same_size: bool = False,
    max_time: int = DEFAULT_MAX_TIME,
    github_repo: str | None = None,
) -> SyncResult:
    token = os.environ.get(token_env, "").strip()
    if not token:
        raise RuntimeError(
            f"Environment variable {token_env} is empty or not set. "
            "Configure GITEE_TOKEN with Gitee personal access token (projects scope)."
        )

    resolved_body = resolve_release_body(title, notes_file, body)
    release_url = f"https://gitee.com/{owner}/{repo}/releases/tag/{tag}"
    local_files = collect_asset_files(assets_dir) if assets_dir is not None else []
    plan = attachment_retention_plan(
        api_base=api_base, owner=owner, repo=repo, token=token,
        tag=tag, prerelease=prerelease, github_repo=github_repo,
    )
    if plan.retained_tag != tag:
        # Gitee documents /latest as the last updated release. Even a notes-only
        # PATCH on a historical tag could send clients to a release without files.
        return SyncResult(None, "skipped", release_url, [], plan.retained_tag)
    if local_files:
        staged = {path.name: path.stat().st_size for path in local_files}
        if plan.expected_sizes is not None and staged != plan.expected_sizes:
            raise RuntimeError(f"Staged files do not match the published GitHub attachments for {tag}")
        if plan.historical and staged.keys() == {"SHA256SUMS.txt"}:
            raise RuntimeError("Only the checksum manifest was staged; refusing to prune historical packages")

    current = get_release_by_tag(api_base=api_base, owner=owner, repo=repo, tag=tag, token=token)
    current_id = int(current["id"]) if current is not None else None
    existing = []
    removed_files = 0
    if local_files:
        if current_id is not None:
            existing = list_attachments(
                api_base=api_base, owner=owner, repo=repo, release_id=current_id, token=token,
            )
        removed_files = prune_historical_attachments(
            api_base=api_base, owner=owner, repo=repo, token=token,
            historical=plan.historical, target_id=current_id,
        )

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
        existing_id=current_id,
    )
    print(f"Gitee release {action}: id={release_id}, tag={tag}", flush=True)

    uploaded_files: list[str] = []
    if local_files:
        uploaded_files = sync_assets(
            api_base=api_base,
            owner=owner,
            repo=repo,
            tag=tag,
            release_id=release_id,
            local_files=local_files,
            existing=existing,
            token=token,
            curl_bin=curl_bin,
            max_workers=max_workers,
            skip_existing_same_size=skip_existing_same_size,
            max_time=max_time,
        )

    return SyncResult(
        release_id=release_id, action=action, release_url=release_url, uploaded_files=uploaded_files,
        retained_tag=plan.retained_tag, removed_files=removed_files,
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
        default=6,
        help="Maximum parallel uploads of remaining assets after priority uploads (default: 6).",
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
        "--github-repo", help="Also check published versions from this source repository via gh."
    )
    check = parser.add_mutually_exclusive_group()
    check.add_argument(
        "--check-sync-needed-file", type=Path,
        help="Read-only: exit 2 if the current release needs uploads or historical attachment cleanup.",
    )
    check.add_argument(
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

    expected_file = args.check_missing_assets_file or args.check_sync_needed_file
    if expected_file is not None:
        try:
            token = os.environ.get(args.token_env, "").strip()
            if not token:
                raise RuntimeError(
                    f"Environment variable {args.token_env} is empty or not set."
                )
            expected_names = [
                line.strip() for line in expected_file.read_text(encoding="utf-8").splitlines()
                if line.strip()
            ]
            expected_sizes = None
            if args.check_sync_needed_file:
                if not expected_names:
                    raise ValueError(f"No expected attachment names in {expected_file}")
                plan = attachment_retention_plan(
                    api_base=args.api_base, owner=args.owner, repo=args.repo, token=token,
                    tag=args.tag, prerelease=args.prerelease, github_repo=args.github_repo,
                )
                if plan.retained_tag != args.tag:
                    print(f"Skipping attachment backfill for {args.tag}; retaining {plan.retained_tag}.")
                    return 0
                if plan.needs_metadata_update:
                    print(f"Gitee release metadata needs synchronization for {args.tag}.")
                    return 2
                expected_sizes = plan.expected_sizes
                for release_id, old_tag in plan.historical.items():
                    if list_attachments(api_base=args.api_base, owner=args.owner, repo=args.repo,
                                        release_id=release_id, token=token):
                        print(f"Historical attachments on {old_tag} need cleanup before syncing {args.tag}.")
                        return 2
            missing = check_missing_assets(
                api_base=args.api_base,
                owner=args.owner,
                repo=args.repo,
                tag=args.tag,
                expected_names=expected_names,
                token=token,
                expected_sizes=expected_sizes,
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
            github_repo=args.github_repo,
        )
    except Exception as exc:
        print(f"Error: {exc}", file=sys.stderr, flush=True)
        return 1

    if result.retained_tag != args.tag:
        message = f"已跳过 {args.tag} 的附件同步，Gitee 附件配额留给 {result.retained_tag}。"
    else:
        message = (f"Gitee {args.tag} 同步完成。已清理 {result.removed_files} 个历史附件，"
                   f"已同步并核对 {len(result.uploaded_files)} 个目标附件。")
    print(message, flush=True)
    if result.release_id is not None:
        print(f"Gitee release {result.release_id}: {result.release_url}", flush=True)
    if summary := os.environ.get("GITHUB_STEP_SUMMARY"):
        with Path(summary).open("a", encoding="utf-8") as output:
            print(message, file=output)
            if result.release_id is not None:
                print(f"\n[Gitee Release]({result.release_url})", file=output)
            if result.uploaded_files:
                print(file=output)
                for filename in result.uploaded_files:
                    print(f"- `{filename}`", file=output)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
