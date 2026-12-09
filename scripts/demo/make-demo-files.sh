#!/bin/bash
# Creates ~/Desktop/Goble Demo/ with realistic dummy files for the marketing video:
# big photos to compress, a HEIC, a screenshot, a short video, a multi-page PDF and a .docx.
#
#   scripts/demo/make-demo-files.sh            # create whatever is missing
#   scripts/demo/make-demo-files.sh --force    # throw the folder's demo files away and redo them
#
# Idempotent: files that already exist are kept, so running it twice changes nothing.
# Built-in macOS tools only (swift + CoreGraphics/AVFoundation, sips, textutil).
# Goble Notch's demo mode (-GobleDemo YES) points the Shelf and Clipboard at these files.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${GOBLE_DEMO_DIR:-$HOME/Desktop/Goble Demo}"
FILES=("Beach-Sunset.png" "Mountain-Lake.png" "City-Lights.jpg" "Product-Shot-Final.jpg"
       "Screenshot 2026-12-09 at 10.24.11.png" "IMG_2048.HEIC" "Sunset-Timelapse.mov"
       "Q4 Report.pdf" "Proposal.docx")

if [[ "${1:-}" == "--force" ]]; then
    # Only our own files (and their "-min" outputs from earlier takes), never anything else.
    for f in "${FILES[@]}"; do rm -f "$OUT/$f"; done
    find "$OUT" -maxdepth 1 -name '*-min.*' -delete 2>/dev/null || true
fi

mkdir -p "$OUT"
echo "Goble demo files → $OUT"

# Photos, screenshot, video and PDF (CoreGraphics / AVFoundation).
swift "$HERE/render-demo-media.swift" "$OUT"

# HEIC from the rendered source photo.
if [[ ! -f "$OUT/IMG_2048.HEIC" ]]; then
    sips -s format heic -s formatOptions 80 "$OUT/.heic-source.jpg" --out "$OUT/IMG_2048.HEIC" >/dev/null
    echo "  + IMG_2048.HEIC"
else
    echo "  = IMG_2048.HEIC (exists)"
fi
rm -f "$OUT/.heic-source.jpg"

# Word document via textutil (HTML → DOCX).
if [[ ! -f "$OUT/Proposal.docx" ]]; then
    TMP_DIR="$(mktemp -d -t goble-proposal)"
    TMP_HTML="$TMP_DIR/proposal.html"
    cat > "$TMP_HTML" <<'HTML'
<html><head><meta charset="utf-8"><title>Proposal</title></head><body style="font-family: Helvetica">
<h1>Website Redesign Proposal</h1>
<p><b>Prepared for:</b> Harbor &amp; Pine Coffee Co.<br><b>Prepared by:</b> Lumen Studio<br><b>Date:</b> 9 December 2026</p>
<h2>1. Goals</h2>
<ul><li>Make ordering ahead take under 30 seconds on a phone.</li>
<li>Tell the story of the roastery with real photography.</li>
<li>Cut page weight in half so the site loads fast on café Wi-Fi.</li></ul>
<h2>2. Scope</h2>
<p>New home page, menu, locations and online shop. A simple content system so the team can post seasonal drinks without a developer.</p>
<h2>3. Timeline</h2>
<table border="1" cellpadding="6"><tr><th>Phase</th><th>Weeks</th></tr>
<tr><td>Discovery &amp; workshops</td><td>2</td></tr><tr><td>Design</td><td>4</td></tr>
<tr><td>Build &amp; content</td><td>5</td></tr><tr><td>Launch &amp; training</td><td>1</td></tr></table>
<h2>4. Investment</h2>
<p>Fixed price of 24,000 USD, paid in three milestones. Hosting and maintenance from 320 USD per month.</p>
<p>We would love to start in January. Questions? Reply to this document or call Maya on +1 415 555 0142.</p>
</body></html>
HTML
    textutil -convert docx "$TMP_HTML" -output "$OUT/Proposal.docx"
    rm -rf "$TMP_DIR"
    echo "  + Proposal.docx"
else
    echo "  = Proposal.docx (exists)"
fi

echo
echo "Sizes:"
for f in "${FILES[@]}"; do
    if [[ -f "$OUT/$f" ]]; then
        printf "  %8s  %s\n" "$(du -h "$OUT/$f" | cut -f1 | tr -d ' ')" "$f"
    else
        printf "  %8s  %s\n" "MISSING" "$f"
    fi
done
printf "  %8s  total\n" "$(du -sh "$OUT" | cut -f1 | tr -d ' ')"
