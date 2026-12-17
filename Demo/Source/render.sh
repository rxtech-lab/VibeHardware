#!/bin/zsh
set -eo pipefail
cd "${0:A:h}"
swiftc -O main.swift -o "$TMPDIR/film"
"$TMPDIR/film" 0 2700 | ffmpeg -v warning -stats -f rawvideo -framerate 30 -pixel_format rgba -video_size 1920x1080 -i - -vf 'scale=out_color_matrix=bt709,format=yuv420p' -colorspace bt709 -color_trc bt709 -color_primaries bt709 -c:v libx264 -preset fast -crf 14 -movflags +faststart -y Picture.mp4
