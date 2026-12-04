#!/usr/bin/env bash
# Tests for post.sh against a stub curl; run with: bash .github/actions/post-to-twitter/post.test.sh
set -uo pipefail

script="$(cd "$(dirname "$0")" && pwd)/post.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/stub"
failures=0

# Records each request and recomputes its OAuth 1.0a signature from the header (RFC 5849)
cat > "$work/stub/curl" <<'STUB'
#!/usr/bin/env bash
export LC_ALL=C
header=$(cat)
output="" data="" form="" url=""
while [[ $# -gt 0 ]]; do
	if [[ $1 == *oauth_* ]]; then
		echo "credentials must not be in the arguments" >> "$STUB_LOG"
	fi
	case $1 in
		--output) output=$2; shift ;;
		-d) data=$2; shift ;;
		-F) form+="${form:+ }$2"; shift ;;
		https://*) url=$1 ;;
	esac
	shift
done

# Percent-encoding and decoding are written out here so the script's own encoding is not trusted
encode() {
	local i char
	for ((i = 0; i < ${#1}; i++)); do
		char=${1:i:1}
		case $char in
			[a-zA-Z0-9._~-]) printf '%s' "$char" ;;
			*) printf '%%%02X' "'$char" ;;
		esac
	done
}

decode() {
	printf '%b' "${1//%/\\x}"
}

declare -A fields=()
while IFS='=' read -r name value; do
	value=${value#\"}
	fields[$name]=$(decode "${value%\"}")
done < <(grep -o 'oauth_[a-z_]*="[^"]*"' <<< "$header")

parameters=""
for name in $(printf '%s\n' "${!fields[@]}" | sort); do
	[[ $name == oauth_signature ]] || parameters+="${parameters:+&}$name=$(encode "${fields[$name]}")"
done
expected=$(printf 'POST&%s&%s' "$(encode "$url")" "$(encode "$parameters")" |
	openssl dgst -sha1 -hmac "$(encode "$CONSUMER_SECRET")&$(encode "$ACCESS_TOKEN_SECRET")" -binary |
	base64)

signed=no
if [[ $header == "Authorization: OAuth "* && ${fields[oauth_signature]-} == "$expected" &&
	${fields[oauth_consumer_key]-} == "$CONSUMER_KEY" && ${fields[oauth_token]-} == "$ACCESS_TOKEN" ]]; then
	signed=yes
fi
echo "$url signed=$signed data=$data form=$form" >> "$STUB_LOG"

if [[ $url == */media/upload ]]; then
	echo '{"data":{"id":"111"}}' > "$output"
	printf '%s' "${UPLOAD_STATUS:-200}"
else
	echo '{"data":{"id":"222"}}' > "$output"
	printf '%s' "${POST_STATUS:-201}"
fi
STUB
chmod +x "$work/stub/curl"
echo image > "$work/image.png"
cp "$work/image.png" "$work/image.gif"

# run [VAR=value...]
run() {
	: > "$work/log"
	: > "$work/output"
	env CURL="$work/stub/curl" STUB_LOG="$work/log" GITHUB_OUTPUT="$work/output" \
		CONSUMER_KEY=ck CONSUMER_SECRET='cs/+=' ACCESS_TOKEN=12-token ACCESS_TOKEN_SECRET='ts&x' \
		MESSAGE=$'A "quoted" $HOME message\nsecond line' IMAGE= "$@" bash "$script" > "$work/stdout" 2>&1
	status=$?
}

check() {
	local name=$1 expected=$2 actual=$3
	if [[ "$actual" != "$expected" ]]; then
		printf 'FAIL %s\n  expected: %s\n  actual:   %s\n' "$name" "$expected" "$actual"
		failures=$((failures + 1))
	fi
}

text='"text":"A \"quoted\" $HOME message\nsecond line"'

run
check "text only: exit status" 0 "$status"
check "text only: requests" "https://api.x.com/2/tweets signed=yes data={$text} form=" "$(cat "$work/log")"
check "text only: output" "url=https://twitter.com/i/status/222" "$(cat "$work/output")"
check "text only: log" "Post published: https://twitter.com/i/status/222" "$(cat "$work/stdout")"

run IMAGE="$work/image.png"
check "image: exit status" 0 "$status"
check "image: requests" \
	"https://api.x.com/2/media/upload signed=yes data= form=media=@$work/image.png media_category=tweet_image
https://api.x.com/2/tweets signed=yes data={$text,\"media\":{\"media_ids\":[\"111\"]}} form=" \
	"$(cat "$work/log")"

run IMAGE="$work/image.gif"
check "gif: category" "media_category=tweet_gif" "$(grep -o 'media_category=[a-z_]*' "$work/log")"

run IMAGE="$work/image.png" UPLOAD_STATUS=403
check "upload fails: exit status" 1 "$status"
check "upload fails: error" "::error::Twitter image upload failed (HTTP 403)" "$(cat "$work/stdout")"
check "upload fails: nothing posted" 1 "$(wc -l < "$work/log")"

run POST_STATUS=401
check "post fails: exit status" 1 "$status"
check "post fails: error" "::error::Twitter post failed (HTTP 401)" "$(cat "$work/stdout")"
check "post fails: no output" "" "$(cat "$work/output")"

if [[ $failures -gt 0 ]]; then
	echo "$failures check(s) failed"
	exit 1
fi
echo "All checks passed"
