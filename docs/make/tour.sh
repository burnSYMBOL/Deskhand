#!/bin/bash
# tour.sh <folder with the pictures of windows/tools/Checks>: fades from page to page. Everything in them is made up.
set -euo pipefail
cd "$(dirname "$0")/.."; P=$1; W=$(mktemp -d); trap 'rm -rf "$W"' EXIT; L=(5-internet 11-connections-dark 28-log 2-windows 18-windows-orange 23-awake); A=(); n=${#L[@]}
for i in "${!L[@]}"; do ffmpeg -v error -y -i "$P/${L[$i]}.png" -i "$P/${L[$(((i+1)%n))]}.png" -filter_complex "[0]scale=1000:720,format=rgba[a];[1]scale=1000:720,format=rgba[b];[a]loop=8:1[a1];[b]loop=8:1[b1];[a1][b1]blend=all_expr='A*(1-(N+1)/8)+B*((N+1)/8)'" -frames:v 7 "$W/$i-%d.png"
  A+=(-d 2600 "$P/${L[$i]}.png"); for k in 1 2 3 4 5 6 7; do A+=(-d 45 "$W/$i-$k.png"); done; done
img2webp -loop 0 -lossy -q 82 -m 4 "${A[@]}" -o tour.webp
