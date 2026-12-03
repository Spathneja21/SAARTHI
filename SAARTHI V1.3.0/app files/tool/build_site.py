#!/usr/bin/env python3
"""Builds the public site the server's Caddy serves (Aura-backend/deploy/site/).

    python3 tool/build_site.py [--apk path/to/app-release.apk]

- /download/  the download page, with the version, size and date of the APK
- /privacy/   docs/legal/privacy-policy.md as a page
- /terms/     docs/legal/terms.md as a page
- /app/       saarthi.apk and version.json (read by the app's update check)

The legal pages are rendered from the Markdown in docs/legal, so the site and
the drafts can't drift apart. Only the Markdown those files use is supported:
headings, paragraphs, bold, italics, links, lists, tables and rules.
No dependencies beyond Python 3.
"""

import argparse
import datetime as dt
import hashlib
import html
import json
import re
import shutil
from pathlib import Path

APP = Path(__file__).resolve().parent.parent  # saarthi/
SITE = APP.parent / "Aura-backend" / "deploy" / "site"
SUPPORT = "saarthi.team01@gmail.com"

# ── Markdown, just enough ───────────────────────────────────────────────────


def inline(text: str) -> str:
    t = html.escape(text, quote=False)
    t = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", t)
    t = re.sub(r"\*(.+?)\*", r"<em>\1</em>", t)
    t = re.sub(r"`(.+?)`", r"<code>\1</code>", t)

    def link(m: re.Match) -> str:
        href = {"privacy-policy.md": "/privacy/", "terms.md": "/terms/"}.get(
            m.group(2), m.group(2)
        )
        return f'<a href="{href}">{m.group(1)}</a>'

    t = re.sub(r"\[(.+?)\]\((.+?)\)", link, t)
    t = re.sub(
        r"(?<![\w/@.:+-])([\w.+-]+@[\w-]+\.[\w.]+)",
        r'<a href="mailto:\1">\1</a>',
        t,
    )
    return t


def markdown(md: str) -> tuple[str, str]:
    """Returns (title, body html)."""
    lines = md.strip().splitlines()
    title = lines[0].lstrip("# ").strip()
    out: list[str] = []
    i = 1
    para: list[str] = []

    def flush():
        if para:
            out.append(f"<p>{inline(' '.join(para))}</p>")
            para.clear()

    while i < len(lines):
        line = lines[i].rstrip()
        if not line.strip():
            flush()
        elif line.strip() == "---":
            flush()
            out.append("<hr>")
        elif line.startswith("### "):
            flush()
            out.append(f"<h3>{inline(line[4:])}</h3>")
        elif line.startswith("## "):
            flush()
            out.append(f"<h2>{inline(line[3:])}</h2>")
        elif line.startswith("- "):
            flush()
            items = []
            while i < len(lines) and lines[i].startswith("- "):
                items.append(f"<li>{inline(lines[i][2:])}</li>")
                i += 1
            out.append("<ul>" + "".join(items) + "</ul>")
            continue
        elif line.startswith("|"):
            flush()
            rows = []
            while i < len(lines) and lines[i].startswith("|"):
                rows.append([c.strip() for c in lines[i].strip("|").split("|")])
                i += 1
            head, body = rows[0], [r for r in rows[1:] if not set("".join(r)) <= set("-: ")]
            out.append(
                '<div class="table"><table><thead><tr>'
                + "".join(f"<th>{inline(c)}</th>" for c in head)
                + "</tr></thead><tbody>"
                + "".join(
                    "<tr>" + "".join(f"<td>{inline(c)}</td>" for c in r) + "</tr>"
                    for r in body
                )
                + "</tbody></table></div>"
            )
            continue
        else:
            para.append(line.strip())
        i += 1
    flush()
    return title, "\n".join(out)


# ── Page shell ──────────────────────────────────────────────────────────────

CSS = """
@font-face{font-family:"Bricolage";src:url(/download/bricolage.ttf) format("truetype");font-weight:600;font-display:swap}
:root{--navy:#33548A;--sky:#789DC9;--mist:#EAEDF3;--ink:#1F2A3F;--muted:#55657F;--enzo:#FF8032;--night:#232836;--card:#fff;--line:rgba(31,42,63,.10)}
@media (prefers-color-scheme:dark){:root{--mist:#232836;--ink:#EAEDF3;--muted:#A3AEC2;--card:#2D3445;--line:rgba(234,237,243,.10);--navy:#9DC1F2}}
*{box-sizing:border-box}
html{-webkit-text-size-adjust:100%}
body{margin:0;background:var(--mist);color:var(--ink);font:16px/1.55 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,system-ui,sans-serif}
a{color:var(--navy)}
.wrap{max-width:720px;margin:0 auto;padding:32px 20px 64px}
.brand{display:flex;align-items:center;gap:12px;text-decoration:none;color:inherit;margin-bottom:28px}
.brand img{width:40px;height:40px;border-radius:10px}
.brand span{font:600 20px/1 Bricolage,system-ui,sans-serif;letter-spacing:-.02em}
h1,h2{font-family:Bricolage,system-ui,sans-serif;font-weight:600;letter-spacing:-.02em;line-height:1.15}
h1{font-size:34px;margin:0 0 8px}
h2{font-size:22px;margin:36px 0 8px}
h3{font-size:17px;margin:24px 0 4px}
hr{border:0;border-top:1px solid var(--line);margin:28px 0}
.table{overflow-x:auto}
table{border-collapse:collapse;width:100%;font-size:14px;margin:12px 0}
th,td{text-align:left;vertical-align:top;padding:10px 12px;border-bottom:1px solid var(--line)}
th{font-weight:600}
footer{margin-top:48px;padding-top:20px;border-top:1px solid var(--line);color:var(--muted);font-size:14px;display:flex;flex-wrap:wrap;gap:8px 20px}
footer a{color:var(--muted)}
"""


def page(title: str, body: str, *, extra_css: str = "", description: str = "") -> str:
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>{html.escape(title)}</title>
<meta name="description" content="{html.escape(description or title)}">
<meta name="theme-color" content="#33548A">
<link rel="icon" href="/download/icon.png">
<style>{CSS}{extra_css}</style>
</head>
<body>
<div class="wrap">
<a class="brand" href="/download/"><img src="/download/icon.png" alt=""><span>Saarthi</span></a>
{body}
<footer>
<span>Team Saarthi · a student project</span>
<a href="/download/">Download</a>
<a href="/privacy/">Privacy</a>
<a href="/terms/">Terms</a>
<a href="mailto:{SUPPORT}">{SUPPORT}</a>
</footer>
</div>
</body>
</html>
"""


DOWNLOAD_CSS = """
.hero{display:grid;gap:24px;align-items:center;grid-template-columns:1fr}
@media (min-width:640px){.hero{grid-template-columns:1fr 200px}}
.hero img.icon{width:140px;height:140px;border-radius:32px;box-shadow:0 18px 40px rgba(31,42,63,.18);justify-self:center;order:-1}
@media (min-width:640px){.hero img.icon{width:200px;height:200px;border-radius:44px;order:0}}
.lead{font-size:18px;color:var(--muted);margin:0 0 24px;max-width:34em}
.btn{display:inline-flex;align-items:center;gap:10px;background:var(--enzo);color:#232836;text-decoration:none;font-weight:600;font-size:17px;padding:14px 22px;border-radius:14px}
.btn:focus-visible{outline:3px solid var(--navy);outline-offset:3px}
.meta{color:var(--muted);font-size:14px;margin-top:10px}
.card{background:var(--card);border:1px solid var(--line);border-radius:20px;padding:20px 22px;margin-top:20px}
.card h2{margin-top:0}
ol{padding-left:22px;margin:8px 0 0}
li{margin:6px 0}
code{font-size:13px;word-break:break-all}
"""


def download_page(info: dict | None) -> str:
    if info:
        size = f"{info['size_mb']:.0f} MB"
        button = (
            f'<a class="btn" href="/app/saarthi.apk" download>Download for Android</a>'
            f'<div class="meta">Version {info["version"]} · {size} · {info["date"]}</div>'
        )
        checksum = (
            '<p class="meta">SHA-256 of the file, if you want to check it: '
            f'<code>{info["sha256"]}</code></p>'
        )
    else:
        button = '<div class="meta">The first build is on its way.</div>'
        checksum = ""
    body = f"""
<section class="hero">
<div>
<h1>Your day, planned around you.</h1>
<p class="lead">Saarthi fits your tasks around your classes and your sleep, reminds you when it's time, and learns when you work best. Enzo, its assistant, takes requests by chat or voice.</p>
{button}
</div>
<img class="icon" src="/download/icon.png" alt="Saarthi's app icon: Enzo, an orange screen-headed robot">
</section>

<div class="card">
<h2>Installing on Android</h2>
<ol>
<li>Tap <strong>Download for Android</strong> and open the file when it finishes.</li>
<li>If your phone asks, allow your browser to <strong>install unknown apps</strong> (Android only asks the first time).</li>
<li>Tap <strong>Install</strong>, then open Saarthi and sign up.</li>
</ol>
<p class="meta">Saarthi isn't on the Play Store yet, which is why Android asks. When a new version is out, the app tells you and links back here.</p>
{checksum}
</div>

<div class="card">
<h2>iPhone</h2>
<p>Not available yet. Saarthi is a student project without a paid Apple developer account, so iPhone builds are only for the team's own testing for now.</p>
</div>

<div class="card">
<h2>Before you start</h2>
<p>Saarthi is in testing: things may change or break. Read the <a href="/privacy/">privacy policy</a> and <a href="/terms/">terms</a>. Questions, problems or account deletion: <a href="mailto:{SUPPORT}">{SUPPORT}</a>.</p>
</div>
"""
    return page(
        "Saarthi: download",
        body,
        extra_css=DOWNLOAD_CSS,
        description="Saarthi plans your day around your classes and sleep. Download the Android app.",
    )


# ── Build ───────────────────────────────────────────────────────────────────


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--apk", type=Path, help="a signed release APK to publish")
    ap.add_argument("--version", help="versionName, e.g. 1.0.0")
    ap.add_argument("--build", type=int, help="versionCode, e.g. 1")
    ap.add_argument("--notes", default="", help="one line: what's new")
    args = ap.parse_args()

    for d in ("download", "privacy", "terms", "app"):
        (SITE / d).mkdir(parents=True, exist_ok=True)
    shutil.copy(APP / "assets/icon/icon_full.png", SITE / "download/icon.png")
    # 1024 px is far more than the page shows (200 px); macOS's sips shrinks it.
    if shutil.which("sips"):
        import subprocess

        subprocess.run(
            ["sips", "-Z", "400", str(SITE / "download/icon.png")],
            check=True,
            capture_output=True,
        )
    shutil.copy(
        APP / "assets/fonts/BricolageGrotesque-SemiBold.ttf",
        SITE / "download/bricolage.ttf",
    )
    shutil.copy(
        APP / "assets/fonts/BricolageGrotesque-OFL.txt",
        SITE / "download/bricolage-OFL.txt",
    )

    for name, src in (("privacy", "privacy-policy.md"), ("terms", "terms.md")):
        title, body = markdown((APP / "docs/legal" / src).read_text())
        (SITE / name / "index.html").write_text(
            page(f"{title}", f"<h1>{inline(title)}</h1>\n{body}")
        )

    version_file = SITE / "app/version.json"
    info = json.loads(version_file.read_text()) if version_file.exists() else None
    if args.apk:
        if not (args.version and args.build):
            ap.error("--apk needs --version and --build")
        data = args.apk.read_bytes()
        shutil.copy(args.apk, SITE / "app/saarthi.apk")
        info = {
            "version": args.version,
            "build": args.build,
            "url": "/download/",
            "apk": "/app/saarthi.apk",
            "notes": args.notes,
            "date": dt.date.today().strftime("%-d %b %Y"),
            "size_mb": round(len(data) / 1_000_000, 1),
            "sha256": hashlib.sha256(data).hexdigest(),
        }
        version_file.write_text(json.dumps(info, indent=2) + "\n")

    (SITE / "download/index.html").write_text(download_page(info))
    print(f"Site built in {SITE}" + (f" (version {info['version']}+{info['build']})" if info else " (no APK yet)"))


if __name__ == "__main__":
    main()
