#!/usr/bin/env bash
# Picks the meetup to announce for a stage and writes the post text to $GITHUB_OUTPUT.
#
# STAGE  week (7 days out) or day (24 hours out)
# NOW    optional ISO 8601 time to use instead of the current time
set -euo pipefail

meetups_dir=${MEETUPS_DIR:-dist/api/v1/meetups}
source_dir=${MEETUP_SOURCE_DIR:-src/Meetup}
now=${NOW:-$(date -Iseconds)}
repository="https://github.com/MergePHP/mergephp-website"

eastern() {
	TZ=America/New_York date -d "$1" "+$2"
}

case $STAGE in
	week)
		wanted_date=""
		[[ $(eastern "$now" %-d) -le 7 ]] || exit 0
		;;
	day)
		wanted_date=$(TZ=America/New_York date -d "$(eastern "$now" %F) 12:00 tomorrow" +%F)
		;;
	*)
		echo "::error::Unknown stage: $STAGE"
		exit 1
		;;
esac

current_month=$(eastern "$now" %Y-%m)
meetups=$(jq -c '.[]' "$meetups_dir/upcoming.json")
meetup=""
while IFS= read -r candidate; do
	[[ -n $candidate ]] || continue
	date_time=$(jq -r '.dateTime' <<< "$candidate")
	meetup_date=$(eastern "$date_time" %F)
	if [[ $meetup_date == "$current_month"-* && (-z $wanted_date || $meetup_date == "$wanted_date") ]]; then
		meetup=$candidate
		break
	fi
done <<< "$meetups"

if [[ -z $meetup ]]; then
	if [[ $STAGE == week ]]; then
		echo "no_meetup=true" >> "$GITHUB_OUTPUT"
	fi
	exit 0
fi

title=$(jq -r '.title' <<< "$meetup")
speaker=$(jq -r '.speakerName' <<< "$meetup")
image=$(jq -r '.image' <<< "$meetup")
youtube_link=$(jq -r '.youTubeLink // empty' <<< "$meetup")
link=${youtube_link:-https://www.youtube.com/@MergePHP/streams}

day=$(eastern "$date_time" %-d)
case $day in
	1 | 21 | 31) suffix="st" ;;
	2 | 22) suffix="nd" ;;
	3 | 23) suffix="rd" ;;
	*) suffix="th" ;;
esac
times="$(eastern "$date_time" %-I%p) Eastern/$(TZ=America/Los_Angeles date -d "$date_time" +%-I%p) Pacific"

# Discord renders <t:...> in each reader's own time zone: F is the full date and time, R is relative
# https://docs.discord.com/developers/reference#message-formatting-formats
timestamp=$(date -d "$date_time" +%s)

case $STAGE in
	week)
		message="Next week at MergePHP: $title with $speaker, $(eastern "$date_time" '%A %B') $day$suffix at $times $link"
		discord_message="Next week at MergePHP: **$title** with $speaker, <t:$timestamp:F> $link"
		;;
	day)
		message="Tomorrow at MergePHP: $title with $speaker at $times $link"
		discord_message="Tomorrow at MergePHP: **$title** with $speaker, starting <t:$timestamp:R> $link"
		;;
esac

{
	echo "title=$title"
	echo "image=$image"
	echo "message=$message"
	echo "discord_message=$discord_message"
	if [[ $STAGE == day && -z $youtube_link ]]; then
		matches=("$source_dir/Meetup$(eastern "$date_time" %Y%m%d)"*.php)
		if [[ -f ${matches[0]} ]]; then
			echo "edit_url=$repository/edit/main/src/Meetup/${matches[0]##*/}"
		else
			echo "edit_url=$repository/tree/main/src/Meetup"
		fi
	fi
} >> "$GITHUB_OUTPUT"
