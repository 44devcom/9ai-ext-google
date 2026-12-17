#!/usr/bin/env bash
# Structural check for schema/*.schema.json. No live GCP and no extra packages.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fail=0
count=0

while IFS= read -r f; do
  count=$((count + 1))
  if ! jq -e '
    ."$schema" == "https://json-schema.org/draft/2020-12/schema"
    and (."$id" | type == "string" and startswith("https://ext.google.44dev/schema/"))
    and (.title | type == "string" and length > 0)
    and (.description | type == "string" and length > 0)
    and .type == "object"
    and .additionalProperties == false
    and (.required | type == "array" and length > 0)
    and (.examples | type == "array" and length > 0)
    and (
      [
        .. | objects | select(has("properties")) | .properties | to_entries[]
        | (.value | type == "object")
          and (.value.description | type == "string" and length > 0)
      ] | all
    )
    and (
      (.properties.kind.const? // null) as $kind
      | (.properties.path.const? // null) as $path
      | (
          ($kind | type != "string")
          or ([.examples[].kind] | all(. == $kind))
        )
        and (
          ($path | type != "string")
          or ([.examples[].path] | all(. == $path))
        )
    )
  ' "$f" >/dev/null; then
    echo "schema check failed: ${f#"$root"/}" >&2
    fail=1
  fi
done < <(find "$root" -name '*.schema.json' | sort)

if [[ "$fail" -ne 0 ]]; then
  exit 1
fi

echo "ok ${count} schemas"
