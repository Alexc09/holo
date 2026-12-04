#!/bin/bash
# Makes the two-voice speech clip the Device Farm UI test imports into holo
# (macOS `say`, Samantha + Daniel voices; spoken names follow the American
# demo-name rule). Output in ios/RunnerUITests/Resources/: holo_df_clip.wav
# (16 kHz mono) and holo_df_clip.m4a (AAC, the format holo records in).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
res="$here/../RunnerUITests/Resources"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
n=0
: > "$work/list.txt"
while IFS='|' read -r voice line; do
  [ -z "$voice" ] && continue
  n=$((n + 1))
  say -v "$voice" -r 140 -o "$work/$n.aiff" "$line"
  ffmpeg -loglevel error -y -i "$work/$n.aiff" -af "apad=pad_dur=1.0" -ar 16000 -ac 1 "$work/$n.wav"
  echo "file '$work/$n.wav'" >> "$work/list.txt"
done < "$here/clip_script.txt"
ffmpeg -loglevel error -y -f concat -safe 0 -i "$work/list.txt" -c:a pcm_s16le "$res/holo_df_clip.wav"
ffmpeg -loglevel error -y -i "$res/holo_df_clip.wav" -c:a aac -b:a 64k "$res/holo_df_clip.m4a"
for f in holo_df_clip.wav holo_df_clip.m4a; do
  ffprobe -v error -show_entries format=duration -of csv=p=0 "$res/$f" | xargs printf "$f: %.0f s\n"
done
