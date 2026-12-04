#!/usr/bin/env bash
# Writes the post for a meetup in this month that is 7, 1 or 0 days away to $GITHUB_OUTPUT.
#
# NOW  optional ISO 8601 time to use instead of the current time
set -euo pipefail

meetups_dir=${MEETUPS_DIR:-dist/api/v1/meetups}
source_dir=${MEETUP_SOURCE_DIR:-src/Meetup}
now=${NOW:-$(date -Iseconds)}
repository="https://github.com/MergePHP/mergephp-website"

eastern() {
	TZ=America/New_York date -d "$1" "+$2"
}

# UTC midnights are always 24 hours apart, so daylight saving time cannot skew the count
days_between() {
	echo $((($(date -u -d "$2" +%s) - $(date -u -d "$1" +%s)) / 86400))
}

today=$(eastern "$now" %F)

meetups=$(jq -c '.[]' "$meetups_dir/all.json")
meetup=""
meetups_left=0
while IFS= read -r candidate; do
	[[ -n $candidate ]] || continue
	date_time=$(jq -r '.dateTime' <<< "$candidate")
	meetup_date=$(eastern "$date_time" %F)
	[[ ${meetup_date%-*} == "${today%-*}" ]] || continue
	days_until=$(days_between "$today" "$meetup_date")
	((days_until >= 0)) || continue
	meetups_left=$((meetups_left + 1))
	echo "Today is $today; the meetup on $meetup_date is $days_until days away"
	case $days_until in
		0 | 1 | 7)
			meetup=$candidate
			break
			;;
	esac
done <<< "$meetups"

if [[ -z $meetup ]]; then
	echo "No post today ($today): no meetup this month is 7, 1 or 0 days away"
	# Report an empty month once, on its first Thursday
	if ((meetups_left == 0)) && [[ $(eastern "$now" %u) == 4 ]] && (($(eastern "$now" %-d) <= 7)); then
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

case $days_until in
	0)
		message="Starting now: $title with $speaker.  Watch live: $link"
		discord_message="Starting now: **$title** with $speaker.  Watch live: $link"
		;;
	1)
		message="Tomorrow at MergePHP: $title with $speaker at $times $link"
		discord_message="Tomorrow at MergePHP: **$title** with $speaker, starting <t:$timestamp:R> $link"
		;;
	7)
		message="Next week at MergePHP: $title with $speaker, $(eastern "$date_time" '%A %B') $day$suffix at $times $link"
		discord_message="Next week at MergePHP: **$title** with $speaker, <t:$timestamp:F> $link"
		;;
esac

{
	echo "title=$title"
	echo "image=$image"
	echo "message=$message"
	echo "discord_message=$discord_message"
	if ((days_until == 1)) && [[ -z $youtube_link ]]; then
		matches=("$source_dir/Meetup$(eastern "$date_time" %Y%m%d)"*.php)
		if [[ -f ${matches[0]} ]]; then
			echo "edit_url=$repository/edit/main/src/Meetup/${matches[0]##*/}"
		else
			echo "edit_url=$repository/tree/main/src/Meetup"
		fi
	fi
} >> "$GITHUB_OUTPUT"
