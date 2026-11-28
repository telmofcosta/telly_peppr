#!/bin/sh
# Turns a frame of a Crystal crash trace into a source line (macOS: needs nm and atos).
#
# Crystal's handler for a segmentation fault prints each frame as "*Name:Type +offset" with no line number.
# Run the binary of `make tunes-debug` (full debug info), then give this the binary, the name and the offset:
#
#   tools/crashline.sh bin/telly-tunes-debug '*TunesGui::App#draw_frame:Nil' 80
#
# A frame is the return address of a call, so the call that crashed is the line of offset - 1.
set -eu
if [ "$#" -ne 3 ]; then
  echo "usage: $0 BINARY FRAME OFFSET" >&2
  exit 2
fi
binary=$1
frame=$2
offset=$3
address=$(nm "$binary" | awk -v name="_$frame" '$3 == name { print $1; exit }')
if [ -z "$address" ]; then
  echo "$0: no symbol $frame in $binary" >&2
  exit 1
fi
target=$(printf '0x%x' $((0x$address + offset - 1)))
atos -o "$binary" -arch "$(uname -m)" -l 0x100000000 "$target"
