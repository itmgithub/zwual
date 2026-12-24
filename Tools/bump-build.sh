#!/bin/sh
# Raises the build number in Config/Version.xcconfig: today's date plus a two-digit
# counter that starts at 01 each day. Run it for every build that is handed out or
# uploaded, not for local debug builds.
set -eu
file=${1:-"$(dirname "$0")/../Config/Version.xcconfig"}

old=$(sed -n 's/^CURRENT_PROJECT_VERSION = \([0-9]\{10\}\)$/\1/p' "$file")
[ -n "$old" ] || { echo "No valid CURRENT_PROJECT_VERSION in $file" >&2; exit 1; }

new=$(date +%Y%m%d)01
# Also covers an old number that is not before today: a build number must always rise
[ "$new" -gt "$old" ] || new=$((old + 1))
case $new in *00) echo "More than 99 builds in one day" >&2; exit 1 ;; esac

sed -i '' "s/^CURRENT_PROJECT_VERSION = .*/CURRENT_PROJECT_VERSION = $new/" "$file"
echo "Build number: $old -> $new"
