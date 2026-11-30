#!/bin/bash
# One-time preparation from the Android APK (The Dark Knight Rises Revived by RedMemories, v1.2).
# Nothing from the APK is part of this repository: it is unpacked next to it.
#   ./setup.sh /path/to/DarkKnightRises.apk
# Layout afterwards (next to this folder):
#   ../apk/DarkKnightRises.apk
#   ../x/lib/arm64-v8a/*.so    the three native libraries
#   ../data/TDKR               the game data (gamedata.zip unpacked, ~1.8 GB)
set -e
R=$(cd "$(dirname "$0")" && pwd)
ROOT=$(dirname "$R")
APK=${1:-$ROOT/apk/DarkKnightRises.apk}
[ -f "$APK" ] || { echo "usage: $0 DarkKnightRises.apk"; exit 1; }
mkdir -p $ROOT/apk $ROOT/x $ROOT/data/TDKR
[ "$APK" -ef $ROOT/apk/DarkKnightRises.apk ] || cp "$APK" $ROOT/apk/DarkKnightRises.apk
APK=$ROOT/apk/DarkKnightRises.apk

echo "== native libraries"
(cd $ROOT/x && unzip -oq $APK 'lib/*' res/drawable/icon_256.png)

echo "== game data"
TMP=$(mktemp -d)
unzip -oq $APK assets/gamedata.zip -d $TMP
(cd $ROOT/data/TDKR && unzip -oq $TMP/assets/gamedata.zip && touch .revived_data_v1)
rm -rf $TMP
echo "== done: ./build.sh sim  or  INSTALL=1 ./build.sh ios"
