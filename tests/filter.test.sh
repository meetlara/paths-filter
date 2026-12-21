#!/usr/bin/env bash
# Runs filter.sh against a local fake of the GitHub API.
# shellcheck disable=SC2016,SC2028 # file names with shell syntax, JSON escapes
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
work="$(mktemp -d)"
python3 tests/fake_api.py "$work" &
server=$!
trap 'kill $server; wait $server 2>/dev/null; rm -rf "$work"' EXIT
until [[ -s "$work/port" ]]; do sleep 0.1; done

failures=0
check() { # name, expected, actual
    if [[ "$2" == "$3" ]]; then echo "ok   $1"; else
        echo "FAIL $1"; echo "     expected: $2"; echo "     actual:   $3"; failures=$((failures + 1)); fi
}
files() { printf '%s\n' "$@" | jq -R '{filename: ., status: "modified"}' | jq -s . > "$work/files.json"; }
run() { # filters, [VAR=value...]; sets $status, $log and $outputs ("a=true b=false")
    : > "$work/output"
    log="$(env GITHUB_API_URL="http://127.0.0.1:$(cat "$work/port")" GITHUB_REPOSITORY=meetlara/some-repo \
        GITHUB_EVENT_NAME=pull_request GITHUB_EVENT_PATH="$work/event.json" GITHUB_OUTPUT="$work/output" \
        GH_TOKEN=t OUTPUT_NAMES="backend frontend tsoa" INPUT_FILTERS="$1" "${@:2}" ./filter.sh 2>&1)"
    status=$?
    outputs="$(paste -sd' ' "$work/output")"
}
rejects() { # name, expected message, filters, [VAR=value...]
    run "${@:3}"
    check "$1: fails without outputs" "1:" "$status:$outputs"
    check "$1: says why" "::error::paths-filter: $2" "$(grep '^::error::' <<< "$log")"
}
echo '{"pull_request":{"number":7}}' > "$work/event.json"
back=$'backend:\n  - \'back/**\'\n'

files back/src/a.ts README.md
run $'backend:\n  - \'.github/**\'\n  - \'back/**\'\ntsoa:\n  - "back/**"\nfrontend:\n  - front/**\n'
check "one output per filter" "0:backend=true tsoa=true frontend=false" "$status:$outputs"
files back/.env; run "$back"; check "dotfiles match" backend=true "$outputs"
files .github/workflows/x.yml; run $'backend:\n  - \'.github/**\''; check "dot directories match" backend=true "$outputs"
files backend.txt back-up/a other/back/a Back/a; run "$back"
check "only that directory, at the root" backend=false "$outputs"
files back; run "$back"; check "the directory itself (a submodule)" backend=true "$outputs"
files db/package.json; run $'backend:\n  - package.json'; check "exact file, not in subdirectories" backend=false "$outputs"
files package.json; run $'# comment\nbackend:\r\n\n  # comment\n- package.json  '; check "exact file; comments, blanks and CRLF" backend=true "$outputs"
echo '[{"filename":"old/a.ts","previous_filename":"back/a.ts","status":"renamed"}]' > "$work/files.json"
run "$back"; check "a file moved out of the directory" backend=true "$outputs"
echo '[{"filename":"x\nback/a","status":"added"},{"filename":"$(touch pwned)`id`","status":"added"}]' > "$work/files.json"
run "$back"; check "newlines and shell syntax in file names" "0:backend=false" "$status:$outputs"
echo '[]' > "$work/files.json"; run "$back"; check "no files" backend=false "$outputs"

many() { jq -n --argjson n "$1" --arg last "$2" '[range($n - 1) | {filename: "docs/\(.)", status: "added"}] + [{filename: $last, status: "added"}]' > "$work/files.json"; }
many 250 back/a; run "$back"; check "reads every page" backend=true "$outputs"
many 200 docs/z; run "$back"; check "exactly two full pages" backend=false "$outputs"
many 3001 back/a; run "$back"; check "more files than GitHub lists: true" backend=true "$outputs"

files back/a
rejects "glob" 'unsupported path "back/*.ts": use "dir/**" or an exact file' $'backend:\n  - \'back/*.ts\''
rejects "negation" 'unsupported path "!back/**": use "dir/**" or an exact file' $'backend:\n  - \'back/**\'\n  - \'!back/**\''
rejects "trailing slash" 'unsupported path "back/": use "dir/**" or an exact file' $'backend:\n  - back/'
rejects "leading ./" 'unsupported path "./back/**": use "dir/**" or an exact file' $'backend:\n  - ./back/**'
rejects "leading ./ in a file" 'unsupported path "./package.json": use "dir/**" or an exact file' $'backend:\n  - ./package.json'
rejects ".. segment" 'unsupported path "back/../db/**": use "dir/**" or an exact file' $'backend:\n  - back/../db/**'
rejects "change type" 'unsupported path "added: back/**": use "dir/**" or an exact file' $'backend:\n  - added: back/**'
rejects "inline list" "unsupported line in filters: backend: ['back/**']" "backend: ['back/**']"
rejects "path before a name" "unsupported line in filters:   - back/**" "  - back/**"
rejects "undeclared output" 'unknown filter "docs": add it to the outputs in action.yml' $'docs:\n  - docs/**'
rejects "filter without paths" 'filter "tsoa" has no paths' "$back"'tsoa:'
rejects "repeated filter" "a filter name is repeated" "$back$back"
rejects "no filters" "filters is empty" ""
api='could not read the files of the pull request (does the job have "pull-requests: read"?)'
echo 403 > "$work/status"; rejects "forbidden" "$api" "$back"; rm "$work/status"
rejects "API down" "$api" "$back" GITHUB_API_URL=http://127.0.0.1:1
echo '{"ref":"refs/heads/main"}' > "$work/event.json"
rejects "push event" "only pull_request events are supported, not push" "$back" GITHUB_EVENT_NAME=push

echo
if [[ $failures -gt 0 ]]; then echo "$failures checks failed"; exit 1; fi
echo "All checks passed"
