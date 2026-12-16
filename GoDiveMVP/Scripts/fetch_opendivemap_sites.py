#!/usr/bin/env python3
"""Fetch all dive sites from the OpenDiveMap API (paginated GeoJSON)."""

from __future__ import annotations

import argparse
import json
import sys
import urllib.error
import urllib.parse
import urllib.request

from opendivemap_catalog_utils import API_BASE, DEFAULT_PAGE_SIZE, feature_to_reference_row


def fetch_page(*, limit: int, offset: int, timeout: float) -> dict:
    query = urllib.parse.urlencode({"limit": limit, "offset": offset})
    url = f"{API_BASE}/sites?{query}"
    request = urllib.request.Request(
        url,
        headers={
            "Accept": "application/json",
            "User-Agent": "GoDiveMVP/1.0 (catalog-builder; +https://github.com/andre495/GoDiveDev)",
        },
    )
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return json.loads(response.read().decode("utf-8"))


def fetch_all_sites(*, page_size: int, timeout: float) -> list[dict]:
    offset = 0
    rows: list[dict] = []
    total_matched: int | None = None

    while True:
        payload = fetch_page(limit=page_size, offset=offset, timeout=timeout)
        features = payload.get("features") or []
        if total_matched is None:
            total_matched = int(payload.get("numberMatched") or 0)
        for feature in features:
            row = feature_to_reference_row(feature)
            if row.get("id") and row.get("name"):
                rows.append(row)
        offset += len(features)
        if not features or offset >= total_matched:
            break

    return rows


def preserve_local_promotions(rows: list[dict], *, output_path: str) -> list[dict]:
    """Keep submission swap links, and GoDive-authored sites OpenDiveMap does not return."""
    try:
        with open(output_path, encoding="utf-8") as handle:
            existing = json.load(handle)
    except (OSError, json.JSONDecodeError):
        return rows
    if not isinstance(existing, list):
        return rows

    promotions_by_id: dict[str, list] = {}
    local_only: list[dict] = []
    fetched_ids = {row.get("id") for row in rows}
    for row in existing:
        if not isinstance(row, dict):
            continue
        site_id = row.get("id")
        refs = row.get("replacesUserReferences")
        if not isinstance(site_id, str) or not site_id:
            continue
        if isinstance(refs, list) and refs:
            promotions_by_id[site_id] = refs
            if site_id not in fetched_ids:
                local_only.append(row)

    for row in rows:
        refs = promotions_by_id.get(row.get("id"))
        if refs:
            row["replacesUserReferences"] = refs
    return rows + local_only


def main() -> int:
    parser = argparse.ArgumentParser(description="Fetch OpenDiveMap dive sites.")
    parser.add_argument(
        "--output",
        type=str,
        default="GoDiveMVP/Resources/Catalog/dive_sites.json",
        help="Output JSON path (reference rows for the app bundle).",
    )
    parser.add_argument("--page-size", type=int, default=DEFAULT_PAGE_SIZE)
    parser.add_argument("--timeout", type=float, default=60.0)
    args = parser.parse_args()

    try:
        rows = fetch_all_sites(page_size=args.page_size, timeout=args.timeout)
    except urllib.error.URLError as exc:
        print(f"Fetch failed: {exc}", file=sys.stderr)
        return 1

    rows = preserve_local_promotions(rows, output_path=args.output)
    rows.sort(key=lambda row: (row.get("name") or "").lower())
    output_path = args.output
    with open(output_path, "w", encoding="utf-8") as handle:
        json.dump(rows, handle, ensure_ascii=False, indent=2)
        handle.write("\n")

    print(f"Wrote {len(rows)} sites to {output_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
