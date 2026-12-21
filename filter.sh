#!/usr/bin/env bash
# Sets one "true"/"false" output per filter. See README.md.
# A wrong "false" skips tests and still looks green, so anything unexpected fails the step.
set -euo pipefail

fail() {
    echo "::error::paths-filter: $1"
    exit 1
}

number="$(jq -r '.pull_request.number // empty' "$GITHUB_EVENT_PATH")"
[[ -n "$number" ]] || fail "only pull_request events are supported, not ${GITHUB_EVENT_NAME:-this one}"

# The filters, as [{name, paths}]. Only this subset of YAML: "name:" and then "- path" lines.
filters="$(jq -nr --arg text "$INPUT_FILTERS" --arg names "$OUTPUT_NAMES" '
    def die: . | halt_error(1);
    ($names | split(" ")) as $names
    | reduce ($text | split("\n")[] | sub("\\s+$"; "") | select(test("^\\s*(#|$)") | not)) as $line ([];
        if $line | test("^[A-Za-z0-9_-]+:$") then . + [{name: $line[:-1], paths: []}]
        elif length > 0 and ($line | test("^\\s*- ")) then
            .[-1].paths += [$line | sub("^\\s*-\\s+"; "") | if test("^(\u0027.*\u0027|\".*\")$") then .[1:-1] else . end]
        else "unsupported line in filters: \($line)" | die end)
    | if length == 0 then "filters is empty" | die else . end
    | if (map(.name) | unique | length) < length then "a filter name is repeated" | die else . end
    | map(
        if .name | IN($names[]) | not then "unknown filter \"\(.name)\": add it to the outputs in action.yml" | die
        elif .paths == [] then "filter \"\(.name)\" has no paths" | die else . end
        | (.paths[] | select(test("^[A-Za-z0-9._@-]+(/[A-Za-z0-9._@-]+)*(/\\*\\*)?$") and (split("/") | any(. == "." or . == "..") | not) | not)
            | "unsupported path \"\(.)\": use \"dir/**\" or an exact file" | die), .)
    | tojson' 2>&1)" || fail "$filters"

# A renamed file counts under both names. GitHub lists 3000 files at most.
files="[]"
for page in {1..30}; do
    rows="$(curl -fsS --retry 3 --max-time 20 \
        -H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github+json" \
        "$GITHUB_API_URL/repos/$GITHUB_REPOSITORY/pulls/$number/files?per_page=100&page=$page")" \
        || fail "could not read the files of the pull request (does the job have \"pull-requests: read\"?)"
    files="$(jq -c --slurpfile files <(echo "$files") \
        '$files[0] + map(.filename, (select(.status == "renamed") | .previous_filename))' <<< "$rows")" \
        || fail "unexpected response from the GitHub API"
    count="$(jq length <<< "$rows")"
    [[ "$count" -eq 100 ]] || break
done
truncated=false
if [[ "$page" -eq 30 && "$count" -eq 100 ]]; then
    truncated=true
    echo "::warning::paths-filter: GitHub does not list all the files of this pull request, so every filter is true"
fi

jq -r --argjson filters "$filters" --argjson truncated "$truncated" '
    . as $files | $filters[]
    | [.paths[] as $path | $files[] | select(
        if $path | endswith("/**") then . == $path[:-3] or startswith($path[:-2]) else . == $path end)] as $matches
    | "\(.name)=\($truncated or $matches != [])"' <<< "$files" | tee -a "$GITHUB_OUTPUT"
