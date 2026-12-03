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
	echo '[]' > "$work/api/upcoming.json"
	echo '[]' > "$work/api/all.json"
}

# fixture <upcoming|all> [meetup...]
fixture() {
	local file=$1
	shift
	printf '%s\n' "$@" | jq -s '.' > "$work/api/${file}.json"
}

run() {
	: > "$work/output"
	STAGE=$1 NOW=$2 MEETUPS_DIR="$work/api" MEETUP_SOURCE_DIR="$work/src" GITHUB_OUTPUT="$work/output" \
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

reset
fixture upcoming "$(meetup $december)"
run week 2026-12-03T20:00:00-05:00
check_run "week text"
check "week text: message" \
	"Next week at MergePHP: Effortless Software Development with Anna Filina, Thursday December 10th at 8PM Eastern/5PM Pacific $streams" \
	"$(output message)"
check "week text: title" "Effortless Software Development" "$(output title)"
check "week text: image" "https://www.mergephp.com/images/placeholder.webp" "$(output image)"
check "week text: no edit_url" "" "$(output edit_url)"

run week 2026-12-10T20:00:00-05:00
check_run "not first Thursday"
check "not first Thursday: no outputs" "" "$(cat "$work/output")"

reset
fixture upcoming "$(meetup 2027-02-11T20:00:00-05:00)"
run week 2027-01-07T20:00:00-05:00
check_run "only next month"
check "only next month: outputs" "no_meetup=true" "$(cat "$work/output")"

reset
fixture upcoming "$(meetup $december)"
run day 2026-12-09T20:00:00-05:00
check_run "day text"
check "day text: message" \
	"Tomorrow at MergePHP: Effortless Software Development with Anna Filina at 8PM Eastern/5PM Pacific $streams" \
	"$(output message)"
check "day text: edit_url" "$edit/Meetup20261210EffortlessSoftwareDevelopment.php" "$(output edit_url)"

rm "$work"/src/*
run day 2026-12-09T20:00:00-05:00
check_run "day, no file"
check "day, no file: edit_url" "$tree" "$(output edit_url)"

reset
fixture upcoming "$(meetup $december 'Effortless Software Development' 'https://www.youtube.com/watch?v=abc')"
run day 2026-12-09T20:00:00-05:00
check_run "day with link"
check "day with link: message" \
	"Tomorrow at MergePHP: Effortless Software Development with Anna Filina at 8PM Eastern/5PM Pacific https://www.youtube.com/watch?v=abc" \
	"$(output message)"
check "day with link: no edit_url" "" "$(output edit_url)"

run day 2026-12-02T20:00:00-05:00
check_run "day, wrong week"
check "day, wrong week: no outputs" "" "$(cat "$work/output")"

reset
fixture all "$(meetup 2026-11-12T20:00:00-05:00 Old)" "$(meetup $december)"
run now 2026-12-10T19:45:00-05:00
check_run "now text"
check "now text: message" \
	"Starting now: Effortless Software Development with Anna Filina.  Watch live: $streams" \
	"$(output message)"
check "now text: no edit_url" "" "$(output edit_url)"

run now 2026-12-03T19:45:00-05:00
check_run "now, other day"
check "now, other day: no outputs" "" "$(cat "$work/output")"

reset
fixture upcoming "$(meetup 2025-10-09T19:00:00-04:00 First)" "$(meetup 2025-10-23T19:00:00-04:00 Second)"
run day 2025-10-22T20:00:00-04:00
check_run "two in a month"
check "two in a month: title" "Second" "$(output title)"

reset
fixture upcoming "$(meetup 2026-11-12T17:00:00-08:00)"
run day 2026-11-11T20:00:00-05:00
check_run "other zone"
check "other zone: message" \
	"Tomorrow at MergePHP: Effortless Software Development with Anna Filina at 8PM Eastern/5PM Pacific $streams" \
	"$(output message)"

for case in 01:1st 02:2nd 03:3rd 11:11th 12:12th 13:13th 21:21st 22:22nd; do
	day=${case%:*}
	reset
	fixture upcoming "$(meetup "2026-12-${day}T20:00:00-05:00")"
	run week 2026-12-01T00:00:00-05:00
	check "ordinal ${case#*:}" "December ${case#*:} at" "$(output message | grep -o 'December [0-9a-z]* at')"
done

reset
# shellcheck disable=SC2016
odd='A "quoted" $HOME `tick`'
fixture all "$(meetup $december "$odd")"
run now 2026-12-10T19:45:00-05:00
check_run "odd title"
check "odd title: title" "$odd" "$(output title)"
check "odd title: message" "Starting now: $odd with Anna Filina.  Watch live: $streams" "$(output message)"

reset
run month 2026-12-03T20:00:00-05:00
check "bad stage: nonzero exit" 1 "$status"

reset
echo 'not json' > "$work/api/upcoming.json"
run day 2026-12-09T20:00:00-05:00
check "unreadable JSON: nonzero exit" yes "$([[ $status -ne 0 ]] && echo yes || echo no)"

if [[ $failures -gt 0 ]]; then
	echo "$failures check(s) failed"
	exit 1
fi
echo "All checks passed"
