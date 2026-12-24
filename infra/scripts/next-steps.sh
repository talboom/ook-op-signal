#!/usr/bin/env bash
#
# After an apply: the DNS records to publish, as a table for the run's summary.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
"$HERE/tofu.sh" output -json | jq -r '
  .endpoint.value as $endpoint
  | "### DNS records",
    "Release the site first (**Deploy**) and open https://\($endpoint) to check it. Then publish these where the domain'"'"'s DNS is managed, in place of the A, AAAA or CNAME record that has the same name. Leave every other record alone, MX and TXT above all: those are the email.",
    "",
    "| Type | Name | Value | Now |",
    "| --- | --- | --- | --- |",
    (.hostnames.value | to_entries[]
      | "| \(if (.key | split(".") | length) == 2 then "ALIAS" else "CNAME" end) | `\(.key)` | `\($endpoint).` | \(.value) |"),
    "",
    "When DNS answers with the new records, run Infrastructure > apply once more: it adds the hostnames that wait, and Scaleway makes their certificates."'
