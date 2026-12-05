#!/usr/bin/env bash
# Tests for post.sh against a stub curl; run with: bash .github/actions/post-to-buffer/post.test.sh
set -uo pipefail

script="$(cd "$(dirname "$0")" && pwd)/post.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/stub"
failures=0

# Records each request and replays Buffer's responses. The key must arrive on
# stdin, never in the arguments.
cat > "$work/stub/curl" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail

original_args=("$@")
stdin=$(cat)
output="" data="" binary="" url=""
headers=()
while [[ $# -gt 0 ]]; do
	case $1 in
		--output) output=$2; shift ;;
		-d) data=$2; shift ;;
		--data-binary) binary=$2; shift ;;
		-H) headers+=("$2"); shift ;;
		--write-out | -X | --config) shift ;;
		https://*) url=$1 ;;
	esac
	shift
done

key_in_args=no
printf '%s\0' "${original_args[@]}" | grep -qaF -- "$API_KEY" && key_in_args=yes
key_in_stdin=no
[[ $stdin == *"$API_KEY"* ]] && key_in_stdin=yes

if [[ $url == https://uploads.buffer.com/* ]]; then
	length="" metadata="" content_type="" upload_offset=""
	for header in "${headers[@]}"; do
		case $header in
			'Upload-Length: '*) length=${header#Upload-Length: } ;;
			'Upload-Metadata: '*) metadata=${header#Upload-Metadata: } ;;
			'Content-Type: '*) content_type=${header#Content-Type: } ;;
			'Upload-Offset: '*) upload_offset=${header#Upload-Offset: } ;;
		esac
	done
	jq -nc --arg file "${binary#@}" --arg length "$length" --arg metadata "$metadata" \
		--arg content_type "$content_type" --arg upload_offset "$upload_offset" \
		--arg key_in_args "$key_in_args" --arg key_in_stdin "$key_in_stdin" \
		'{kind:"upload", file:$file, length:$length, metadata:$metadata, content_type:$content_type, upload_offset:$upload_offset, key_in_args:$key_in_args, key_in_stdin:$key_in_stdin}' >> "$STUB_LOG"
	code=${UPLOAD_STATUS:-201}
	if [[ -n ${UPLOAD_EMPTY_BODY:-} ]]; then
		body=''
	elif [[ $code == 200 || $code == 201 ]]; then
		body='{"id":"asset123","type":"image","status":"ready"}'
	else
		body='You are not allowed to upload to this organization.'
	fi
else
	jq -nc --argjson data "$data" --arg key_in_args "$key_in_args" --arg key_in_stdin "$key_in_stdin" \
		'{kind:"graphql", data:$data, key_in_args:$key_in_args, key_in_stdin:$key_in_stdin}' >> "$STUB_LOG"
	query=$(jq -r '.query // empty' <<< "$data")
	code=${GRAPHQL_STATUS:-200}
	if [[ -n ${GRAPHQL_ERROR:-} ]]; then
		body=$(jq -nc --arg message "$GRAPHQL_ERROR" '{errors:[{message:$message}]}')
	elif [[ $query == *CreatePost* ]]; then
		if [[ -n ${CREATE_MUTATION_ERROR:-} ]]; then
			body=$(jq -nc --arg message "$CREATE_MUTATION_ERROR" '{data:{createPost:{message:$message}}}')
		else
			status=${CREATE_STATUS:-sent}
			link=${CREATE_LINK:-}
			[[ $status == sent && -z $link ]] && link="https://x.com/mergephp/status/999"
			body=$(jq -nc --arg status "$status" --arg link "$link" \
				'{data:{createPost:{post:{id:"post123", status:$status, externalLink:(if $link == "" then null else $link end)}}}}')
		fi
	elif [[ $query == *GetPost* ]]; then
		if [[ ${GETPOST_STATUS:-sent} == error ]]; then
			body=$(jq -nc --arg message "${GETPOST_ERROR:-publishing error}" \
				'{data:{post:{status:"error", externalLink:null, error:{message:$message}}}}')
		else
			status=${GETPOST_STATUS:-sent}
			link=${GETPOST_LINK:-https://x.com/mergephp/status/999}
			body=$(jq -nc --arg status "$status" --arg link "$link" \
				'{data:{post:{status:$status, externalLink:$link, error:null}}}')
		fi
	else
		body='{"data":{}}'
	fi
fi

[[ -n $output ]] && printf '%s' "$body" > "$output"
printf '%s' "$code"
STUB
chmod +x "$work/stub/curl"
printf 'image\n' > "$work/image.png"

api_key='buf_test_key_do_not_leak'

# run [VAR=value...]
run() {
	: > "$work/log"
	: > "$work/output"
	env CURL="$work/stub/curl" STUB_LOG="$work/log" GITHUB_OUTPUT="$work/output" \
		API_KEY="$api_key" CHANNEL_ID=chan123 ORGANIZATION_ID=org123 \
		MESSAGE=$'A "quoted" $HOME message\nsecond line' IMAGE= \
		WAIT_SECONDS=10 POLL_SECONDS=0 "$@" bash "$script" > "$work/stdout" 2>&1
	status=$?
}

check() {
	local name=$1 expected=$2 actual=$3
	if [[ "$actual" != "$expected" ]]; then
		printf 'FAIL %s\n  expected: %s\n  actual:   %s\n' "$name" "$expected" "$actual"
		failures=$((failures + 1))
	fi
}

log_graphql() { jq -c 'select(.kind == "graphql") | .data' "$work/log"; }
log_upload() { jq -c 'select(.kind == "upload")' "$work/log"; }

run
check "text only: exit status" 0 "$status"
check "text only: one request" 1 "$(grep -c '"kind":"graphql"' "$work/log")"
check "text only: immediate mode" shareNow "$(log_graphql | jq -r '.variables.input.mode')"
check "text only: automatic scheduling" automatic "$(log_graphql | jq -r '.variables.input.schedulingType')"
check "text only: text" $'A "quoted" $HOME message\nsecond line' "$(log_graphql | jq -r '.variables.input.text')"
check "text only: no assets" null "$(log_graphql | jq -c '.variables.input.assets // null')"
check "text only: output" "url=https://x.com/mergephp/status/999" "$(cat "$work/output")"
check "text only: log" "Post published: https://x.com/mergephp/status/999" "$(cat "$work/stdout")"
check "text only: key stays out of arguments" 0 "$(jq -r 'select(.key_in_args == "yes") | 1' "$work/log" | wc -l | tr -d ' ')"
check "text only: key arrives on stdin" 1 "$(jq -r 'select(.key_in_stdin == "yes") | 1' "$work/log" | wc -l | tr -d ' ')"

run IMAGE="$work/image.png"
check "image: exit status" 0 "$status"
check "image: uploads once" 1 "$(grep -c '"kind":"upload"' "$work/log")"
check "image: upload length" "$(wc -c < "$work/image.png" | tr -d ' ')" "$(log_upload | jq -r '.length')"
check "image: upload filename" "filename $(printf %s image.png | base64 | tr -d '\n')" "$(log_upload | jq -r '.metadata' | cut -d, -f1)"
check "image: upload organization" "organizationId $(printf %s org123 | base64 | tr -d '\n')" "$(log_upload | jq -r '.metadata' | cut -d, -f2)"
check "image: upload content type" "application/offset+octet-stream" "$(log_upload | jq -r '.content_type')"
check "image: upload offset" 0 "$(log_upload | jq -r '.upload_offset')"
check "image: attaches asset" asset123 "$(log_graphql | jq -r '.variables.input.assets[0].image.id')"
check "image: still posts now" shareNow "$(log_graphql | jq -r '.variables.input.mode')"
check "image: key stays out of arguments" 0 "$(jq -r 'select(.key_in_args == "yes") | 1' "$work/log" | wc -l | tr -d ' ')"

run IMAGE="$work/image.png" ORGANIZATION_ID=
check "image without organization: exit status" 1 "$status"
check "image without organization: error" "::error::Buffer image upload failed: organization-id is required to upload an image" "$(cat "$work/stdout")"
check "image without organization: no requests" 0 "$(wc -l < "$work/log" | tr -d ' ')"

run CHANNEL_ID=
check "missing channel: exit status" 1 "$status"
check "missing channel: error" "::error::Buffer setup failed: channel-id is required" "$(cat "$work/stdout")"
check "missing channel: no requests" 0 "$(wc -l < "$work/log" | tr -d ' ')"

run CREATE_MUTATION_ERROR="Channel not found"
check "mutation error: exit status" 1 "$status"
check "mutation error: message" "::error::Buffer post failed: Channel not found" "$(cat "$work/stdout")"

run GRAPHQL_ERROR="Insufficient scope. Required: posts:write"
check "graphql error: exit status" 1 "$status"
check "graphql error: message" "::error::Buffer post failed: Insufficient scope. Required: posts:write" "$(cat "$work/stdout")"

run CREATE_STATUS=scheduled GETPOST_STATUS=sent GETPOST_LINK=https://x.com/mergephp/status/321
check "polls until sent: exit status" 0 "$status"
check "polls until sent: two requests" 2 "$(grep -c '"kind":"graphql"' "$work/log")"
check "polls until sent: output" "url=https://x.com/mergephp/status/321" "$(cat "$work/output")"

run CREATE_STATUS=scheduled GETPOST_STATUS=error GETPOST_ERROR="Could not publish"
check "publishing error: exit status" 1 "$status"
check "publishing error: message" "::error::Buffer post failed: Could not publish" "$(cat "$work/stdout")"

	run UPLOAD_STATUS=403 IMAGE="$work/image.png"
check "upload failure: exit status" 1 "$status"
check "upload failure: message" "::error::Buffer image upload failed: You are not allowed to upload to this organization." "$(cat "$work/stdout")"
check "upload failure: nothing posted" 0 "$(grep -c '"kind":"graphql"' "$work/log")"

run UPLOAD_EMPTY_BODY=1 IMAGE="$work/image.png"
check "upload empty body: exit status" 1 "$status"
check "upload empty body: message" "::error::Buffer image upload failed: no asset ID returned" "$(cat "$work/stdout")"

if [[ $failures -gt 0 ]]; then
	echo "$failures check(s) failed"
	exit 1
fi
echo "All checks passed"
