#!/usr/bin/env bash
# Tests for prepare-meetup-post.sh; run with: bash .github/scripts/prepare-meetup-post.test.sh
set -uo pipefail

script="$(cd "$(dirname "$0")" && pwd)/prepare-meetup-post.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

streams="https://www.youtube.com/@MergePHP/streams"
edit="https://github.com/MergePHP/mergephp-website/edit/main/src/Meetup"
tree="https://github.com/MergePHP/mergephp-website/tree/main/src/Meetup"
december="2026-12-10T20:00:00-05:00"
failures=0

meetup() {
	local date_time=$1 title=${2:-Effortless Software Development} link=${3:-}
	jq -nc --arg dateTime "$date_time" --arg title "$title" --arg link "$link" '{
		title: $title,
		speakerName: "Anna Filina",
		dateTime: $dateTime,
		image: "https://www.mergephp.com/images/placeholder.webp",
		youTubeLink: (if $link == "" then null else $link end)
	}'
}

reset() {
	rm -rf "$work/api" "$work/src"
	mkdir -p "$work/api" "$work/src"
	touch "$work/src/Meetup20261210EffortlessSoftwareDevelopment.php"
	echo '[]' > "$work/api/all.json"
}

# fixture [meetup...]
fixture() {
	printf '%s\n' "$@" | jq -s '.' > "$work/api/all.json"
}

# run <now>
run() {
	: > "$work/output"
	NOW=$1 MEETUPS_DIR="$work/api" MEETUP_SOURCE_DIR="$work/src" GITHUB_OUTPUT="$work/output" \
		bash "$script" > "$work/log" 2>&1
	status=$?
}

output() {
	sed -n "s/^$1=//p" "$work/output"
}

check() {
	local name=$1 expected=$2 actual=$3
	if [[ "$actual" != "$expected" ]]; then
		printf 'FAIL %s\n  expected: %s\n  actual:   %s\n' "$name" "$expected" "$actual"
		failures=$((failures + 1))
	fi
}

check_run() {
	check "$1: exit status" 0 "$status"
}

check_nothing() {
	check_run "$1"
	check "$1: no outputs" "" "$(cat "$work/output")"
	check "$1: says why" "yes" "$(grep -q '^No post today' "$work/log" && echo yes || echo no)"
}

reset
fixture "$(meetup 2026-11-12T20:00:00-05:00 Old)" "$(meetup $december)"
run 2026-12-03T19:45:00-05:00
check_run "7 days"
check "7 days: message" \
	"Next week at MergePHP: Effortless Software Development with Anna Filina, Thursday December 10th at 8PM Eastern/5PM Pacific $streams" \
	"$(output message)"
check "7 days: title" "Effortless Software Development" "$(output title)"
check "7 days: image" "https://www.mergephp.com/images/placeholder.webp" "$(output image)"
check "7 days: no edit_url" "" "$(output edit_url)"
check "7 days: discord_message" \
	"Next week at MergePHP: **Effortless Software Development** with Anna Filina, <t:1796950800:F> $streams" \
	"$(output discord_message)"

run 2026-12-09T19:45:00-05:00
check_run "1 day"
check "1 day: message" \
	"Tomorrow at MergePHP: Effortless Software Development with Anna Filina at 8PM Eastern/5PM Pacific $streams" \
	"$(output message)"
check "1 day: edit_url" "$edit/Meetup20261210EffortlessSoftwareDevelopment.php" "$(output edit_url)"
check "1 day: discord_message" \
	"Tomorrow at MergePHP: **Effortless Software Development** with Anna Filina, starting <t:1796950800:R> $streams" \
	"$(output discord_message)"

run 2026-12-10T19:45:00-05:00
check_run "same day"
check "same day: message" \
	"Starting now: Effortless Software Development with Anna Filina.  Watch live: $streams" \
	"$(output message)"
check "same day: no edit_url" "" "$(output edit_url)"
check "same day: discord_message" \
	"Starting now: **Effortless Software Development** with Anna Filina.  Watch live: $streams" \
	"$(output discord_message)"

for day in 02 04 08 11; do
	run "2026-12-${day}T19:45:00-05:00"
	check_nothing "December $day"
done

# Runs start just after midnight and wait for the evening, so the time of day must not matter
run 2026-12-10T00:17:00-05:00
check "early morning run: message" "Starting now" "$(output message | cut -c1-12)"
run 2026-12-09T11:40:00-05:00
check "delayed morning run: message" "Tomorrow" "$(output message | cut -c1-8)"
# 00:45 UTC on the 11th is 7:45pm Eastern on the 10th
run 2026-12-11T00:45:00Z
check "UTC clock in the evening: message" "Starting now" "$(output message | cut -c1-12)"

rm "$work"/src/*
run 2026-12-09T19:45:00-05:00
check "1 day, no file: edit_url" "$tree" "$(output edit_url)"

reset
fixture "$(meetup $december 'Effortless Software Development' 'https://www.youtube.com/watch?v=abc')"
run 2026-12-09T19:45:00-05:00
check "1 day with link: message" \
	"Tomorrow at MergePHP: Effortless Software Development with Anna Filina at 8PM Eastern/5PM Pacific https://www.youtube.com/watch?v=abc" \
	"$(output message)"
check "1 day with link: no edit_url" "" "$(output edit_url)"

reset
fixture "$(meetup 2027-01-05T20:00:00-05:00 Past)" "$(meetup 2027-02-11T20:00:00-05:00)"
run 2027-01-07T19:45:00-05:00
check_run "no meetup left this month"
check "no meetup left this month: outputs" "no_meetup=true" "$(cat "$work/output")"
run 2027-01-06T19:45:00-05:00
check_nothing "no meetup, first Wednesday"
run 2027-01-14T19:45:00-05:00
check_nothing "no meetup, second Thursday"

reset
fixture "$(meetup 2026-10-01T20:00:00-04:00)"
run 2026-09-30T19:45:00-04:00
check_nothing "meetup tomorrow but next month"

reset
fixture "$(meetup 2025-10-09T19:00:00-04:00 First)" "$(meetup 2025-10-23T19:00:00-04:00 Second)"
run 2025-10-22T19:45:00-04:00
check "two in a month: title" "Second" "$(output title)"

reset
fixture "$(meetup 2026-11-12T17:00:00-08:00)"
run 2026-11-11T19:45:00-05:00
check "other zone: message" \
	"Tomorrow at MergePHP: Effortless Software Development with Anna Filina at 8PM Eastern/5PM Pacific $streams" \
	"$(output message)"

reset
fixture "$(meetup 2026-11-08T20:00:00-05:00)"
run 2026-11-01T19:45:00-05:00
check "across a clock change: message" "Next week" "$(output message | cut -c1-9)"

for case in 08:8th 11:11th 12:12th 13:13th 21:21st 22:22nd 23:23rd 31:31st; do
	day=${case%:*}
	reset
	fixture "$(meetup "2026-12-${day}T20:00:00-05:00")"
	run "$(printf '2026-12-%02dT19:45:00-05:00' $((10#$day - 7)))"
	check "ordinal ${case#*:}" "December ${case#*:} at" "$(output message | grep -o 'December [0-9a-z]* at')"
done

reset
# shellcheck disable=SC2016
odd='A "quoted" $HOME `tick`'
fixture "$(meetup $december "$odd")"
run 2026-12-10T19:45:00-05:00
check_run "odd title"
check "odd title: title" "$odd" "$(output title)"
check "odd title: message" "Starting now: $odd with Anna Filina.  Watch live: $streams" "$(output message)"

reset
echo 'not json' > "$work/api/all.json"
run 2026-12-09T19:45:00-05:00
check "unreadable JSON: nonzero exit" yes "$([[ $status -ne 0 ]] && echo yes || echo no)"

if [[ $failures -gt 0 ]]; then
	echo "$failures check(s) failed"
	exit 1
fi
echo "All checks passed"
