#!/usr/bin/env bash
# Publishes MESSAGE, with IMAGE if set, to a Buffer channel immediately.
#
# Posts use `mode: shareNow` so they go out now rather than waiting for the next
# slot in the channel's queue, matching how the other social posters behave.
# Media has to be uploaded to Buffer first and attached by asset ID.
#
#   CURL  optional path to the curl executable
set -euo pipefail

curl=${CURL:-curl}
api="https://api.buffer.com"
uploads="https://uploads.buffer.com/uploads"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail() {
	echo "::error::Buffer $1 failed${2:+: $2}"
	exit 1
}

[[ -n ${API_KEY:-} ]] || fail "setup" "api-key is required"
[[ -n ${CHANNEL_ID:-} ]] || fail "setup" "channel-id is required"

# A single GraphQL request. The response body lands in "$work/body" and the HTTP
# status in $status. The key travels through stdin so it never appears in the
# process list.
graphql() {
	local query=$1 variables=${2:-'{}'}
	status=$(printf 'header = "Authorization: Bearer %s"\nheader = "Content-Type: application/json"\n' "$API_KEY" |
		"$curl" --silent \
			--output "$work/body" \
			--write-out '%{http_code}' \
			--config - \
			-X POST "$api" \
			-d "$(jq -nc --arg query "$query" --argjson variables "$variables" '{query: $query, variables: $variables}')" || true)
}

# The first GraphQL error or typed mutation error in the current response, if any.
error_message() {
	jq -r '.errors[0].message // .data.createPost.message // empty' "$work/body" 2>/dev/null || true
}

# Upload FILE to Buffer, storing the resulting asset ID in image_id. Buffer's
# upload service speaks tus; a single request carries the whole file when it
# includes Upload-Offset: 0 and the standard offset content type.
upload_asset() {
	local file=$1 name size metadata detail
	[ -n "${ORGANIZATION_ID:-}" ] || fail "image upload" "organization-id is required to upload an image"
	name=$(basename "$file")
	size=$(wc -c < "$file" | tr -d ' ')
	metadata="filename $(printf '%s' "$name" | base64 | tr -d '\n'),organizationId $(printf '%s' "$ORGANIZATION_ID" | base64 | tr -d '\n')"
	status=$(printf 'header = "Authorization: Bearer %s"\n' "$API_KEY" |
		"$curl" --silent \
			--output "$work/asset" \
			--write-out '%{http_code}' \
			--config - \
			-H 'Tus-Resumable: 1.0.0' \
			-H 'Content-Type: application/offset+octet-stream' \
			-H "Upload-Length: ${size}" \
			-H 'Upload-Offset: 0' \
			-H "Upload-Metadata: ${metadata}" \
			--data-binary @"$file" \
			"$uploads" || true)
	if [[ $status != 200 && $status != 201 ]]; then
		detail=$(tr -d '\r\n' < "$work/asset" 2>/dev/null || true)
		fail "image upload" "${detail:0:300}"
	fi
	image_id=$(jq -r '.id // empty' "$work/asset")
	[[ -n $image_id ]] || fail "image upload" "no asset ID returned"
}

image_id=""
[[ -z ${IMAGE:-} ]] || upload_asset "$IMAGE"

input=$(jq -nc \
	--arg text "$MESSAGE" \
	--arg channel "$CHANNEL_ID" \
	--arg image "$image_id" \
	'{
		text: $text,
		channelId: $channel,
		schedulingType: "automatic",
		mode: "shareNow"
	} + (if $image != "" then {assets: [{image: {id: $image}}]} else {} end)')

graphql 'mutation CreatePost($input: CreatePostInput!) {
	createPost(input: $input) {
		... on PostActionSuccess { post { id status externalLink } }
		... on MutationError { message }
	}
}' "$(jq -nc --argjson input "$input" '{input: $input}')"
[[ $status =~ ^2[0-9]{2}$ ]] || fail "post" "HTTP ${status:-unknown}"
message=$(error_message)
[[ -z $message ]] || fail "post" "$message"

post_id=$(jq -r '.data.createPost.post.id // empty' "$work/body")
[[ -n $post_id ]] || fail "post" "no post ID returned"
post_status=$(jq -r '.data.createPost.post.status // empty' "$work/body")
url=$(jq -r '.data.createPost.post.externalLink // empty' "$work/body")

# shareNow hands the post to a worker, so the URL can trail the response. Poll
# briefly until the post is sent, giving up when publishing reports an error.
deadline=$((SECONDS + ${WAIT_SECONDS:-120}))
while [[ $post_status != sent && $SECONDS -lt $deadline ]]; do
	sleep "${POLL_SECONDS:-5}"
	graphql 'query GetPost($input: PostInput!) {
		post(input: $input) { status externalLink error { message } }
	}' "$(jq -nc --arg id "$post_id" '{input: {id: $id}}')"
	[[ $status =~ ^2[0-9]{2}$ ]] || break
	poll_error=$(jq -r '.errors[0].message // empty' "$work/body" 2>/dev/null || true)
	[[ -z $poll_error ]] || fail "post" "$poll_error"
	post_status=$(jq -r '.data.post.status // empty' "$work/body")
	url=$(jq -r '.data.post.externalLink // empty' "$work/body")
	[[ $post_status != error ]] || fail "post" "$(jq -r '.data.post.error.message // "publishing error"' "$work/body")"
done

if [[ -n $url ]]; then
	echo "Post published: $url"
	echo "url=$url" >> "${GITHUB_OUTPUT:-/dev/null}"
else
	echo "::warning::Buffer accepted the post but did not report a URL yet (status: ${post_status:-unknown})"
fi

# The post was accepted even if its URL is not available yet, so only a
# publishing failure or an unexpected state counts as a failed post.
[[ $post_status == sent || $post_status == scheduled || $post_status == sending ]] ||
	fail "post" "unexpected status: ${post_status:-unknown}"
