#!/usr/bin/env python3
"""Bundle the untouched web/ build into a single all-in-one portable HTML file."""
import base64
import mimetypes
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WEB_DIR = os.path.join(ROOT, "web")
DIST_DIR = os.path.join(ROOT, "dist")
OUT_FILE = os.path.join(DIST_DIR, "King-Kai-Da-Emperor-Standalone.html")

MIME_OVERRIDES = {
    ".webp": "image/webp",
    ".gif": "image/gif",
    ".png": "image/png",
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".svg": "image/svg+xml",
}


def to_data_uri(path: str) -> str:
    ext = os.path.splitext(path)[1].lower()
    mime = MIME_OVERRIDES.get(ext) or mimetypes.guess_type(path)[0] or "application/octet-stream"
    with open(path, "rb") as f:
        b64 = base64.b64encode(f.read()).decode("ascii")
    return f"data:{mime};base64,{b64}"


def main() -> int:
    os.makedirs(DIST_DIR, exist_ok=True)
    with open(os.path.join(WEB_DIR, "index.html"), "r", encoding="utf-8") as f:
        html = f.read()
    with open(os.path.join(WEB_DIR, "vault.css"), "r", encoding="utf-8") as f:
        css = f.read()
    with open(os.path.join(WEB_DIR, "vault.js"), "r", encoding="utf-8") as f:
        js = f.read()

    # Build data URI map for every asset referenced by index.html / vault.js
    assets_dir = os.path.join(WEB_DIR, "assets")
    asset_map = {}
    for name in sorted(os.listdir(assets_dir)):
        full = os.path.join(assets_dir, name)
        if not os.path.isfile(full):
            continue
        # Skip large og card (only used for remote social meta tags) and gif fallback if webp is embedded
        if name == "kai-og.png":
            continue
        asset_map[f"assets/{name}"] = to_data_uri(full)

    # Inline stylesheet and script without mutating anything in web/
    css_tag = '<link rel="stylesheet" href="vault.css">'
    if css_tag not in html:
        print("Error: vault.css link tag not found in web/index.html", file=sys.stderr)
        return 1
    html = html.replace(css_tag, f"<style>\n{css}\n</style>", 1)

    js_safe = js.replace("</script>", "<\\/script>")
    # Replace asset string references inside JS with their embedded data URIs
    for rel, uri in asset_map.items():
        js_safe = js_safe.replace(f"'{rel}'", f"'{uri}'").replace(f'"{rel}"', f'"{uri}"')

    # Replace asset references in HTML attributes
    for rel, uri in asset_map.items():
        html = html.replace(f'"{rel}"', f'"{uri}"').replace(f"'{rel}'", f"'{uri}'")

    script_tag = '<script src="vault.js" defer></script>'
    if script_tag not in html:
        print("Error: vault.js script tag not found in web/index.html", file=sys.stderr)
        return 1
    html = html.replace(script_tag, f"<script>\n{js_safe}\n</script>", 1)

    with open(OUT_FILE, "w", encoding="utf-8") as f:
        f.write(html)
    print(f"Built {OUT_FILE} ({os.path.getsize(OUT_FILE):,} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
