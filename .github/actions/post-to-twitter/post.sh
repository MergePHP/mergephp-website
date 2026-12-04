#!/usr/bin/env bash
# Publishes MESSAGE, with IMAGE if set, to Twitter without ever printing the credentials or Twitter's response.
#
# Requests are signed with OAuth 1.0a: https://docs.x.com/fundamentals/authentication/oauth-1-0a/creating-a-signature
#
# CURL  optional path to the curl executable
set -euo pipefail

curl=${CURL:-curl}
api="https://api.x.com/2"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail() {
	echo "::error::Twitter $1 failed (HTTP ${status:-unknown})"
	exit 1
}

encode() {
	jq -rn --arg value "$1" '$value | @uri'
}

# The signature covers the method, URL and OAuth fields, but not a JSON or multipart body
authorization() {
	local url=$1 name parameters="" header="" signature
	local -A oauth=(
		[oauth_consumer_key]=$CONSUMER_KEY
		[oauth_nonce]=$(openssl rand -hex 16)
		[oauth_signature_method]=HMAC-SHA1
		[oauth_timestamp]=$(date +%s)
		[oauth_token]=$ACCESS_TOKEN
		[oauth_version]=1.0
	)
	for name in $(printf '%s\n' "${!oauth[@]}" | LC_ALL=C sort); do
		parameters+="${parameters:+&}${name}=$(encode "${oauth[$name]}")"
		header+="${name}=\"$(encode "${oauth[$name]}")\", "
	done
	signature=$(printf 'POST&%s&%s' "$(encode "$url")" "$(encode "$parameters")" |
		openssl dgst -sha1 -hmac "$(encode "$CONSUMER_SECRET")&$(encode "$ACCESS_TOKEN_SECRET")" -binary |
		base64)
	printf 'Authorization: OAuth %soauth_signature="%s"' "$header" "$(encode "$signature")"
}

# The header goes through stdin so the token never appears in the process list
request() {
	local url=$1
	shift
	status=$(authorization "$url" | "$curl" \
		--silent \
		--output "$work/body" \
		--write-out '%{http_code}' \
		-H @- \
		-X POST \
		"$@" \
		"$url" || true)
}

media_id=""
if [[ -n $IMAGE ]]; then
	category=tweet_image
	[[ ${IMAGE,,} != *.gif ]] || category=tweet_gif
	request "$api/media/upload" -F "media=@$IMAGE" -F "media_category=$category"
	[[ $status =~ ^2[0-9]{2}$ ]] || fail "image upload"
	media_id=$(jq -r '.data.id // empty' "$work/body")
	[[ -n $media_id ]] || fail "image upload"
fi

payload=$(jq -nc --arg text "$MESSAGE" --arg media "$media_id" \
	'{text: $text} + (if $media != "" then {media: {media_ids: [$media]}} else {} end)')
request "$api/tweets" -H "Content-Type: application/json" -d "$payload"
[[ $status == 201 ]] || fail "post"

post_id=$(jq -r '.data.id // empty' "$work/body")
if [[ -n $post_id ]]; then
	url="https://twitter.com/i/status/$post_id"
	echo "Post published: $url"
	echo "url=$url" >> "$GITHUB_OUTPUT"
fi
