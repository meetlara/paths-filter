# paths-filter

Tells which parts of the repository a pull request changes, so a workflow can skip the jobs that do not need to run.

It is a composite action: one bash script that uses `curl` and `jq`, already on GitHub's runners. It has no dependencies and
needs no checkout.

## Usage

```yaml
on: pull_request

jobs:
  changes:
    runs-on: ubuntu-latest
    permissions:
      pull-requests: read
    outputs:
      backend: ${{ steps.filter.outputs.backend }}
    steps:
      - uses: meetlara/paths-filter@<commit-sha> # master YYYY-MM-DD
        id: filter
        with:
          filters: |
            backend:
              - '.github/**'
              - 'back/**'

  build:
    needs: changes
    if: ${{ needs.changes.outputs.backend == 'true' }}
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v6
      - run: npm test
```

Each filter sets an output with its name: `true` if any changed file matches one of its paths, else `false`.

## What it supports

- **Events:** `pull_request` and the others that carry a pull request, such as `pull_request_target`.
- **Paths:** `dir/**` (everything under a directory, dotfiles included) or an exact file. No other globs.
- **Filter names:** `backend`, `frontend` and `tsoa`. A composite action cannot create outputs on the fly, so a new name has to be
  added to `action.yml`, in `outputs` and in `OUTPUT_NAMES`.
- **Renames** count under both the old and the new name.

Anything else fails the step, API errors included: a wrong `false` would skip the tests and still look green. If a pull request
has more files than GitHub lists (3000), every filter is `true`.

## Tests

```bash
tests/filter.test.sh
```
