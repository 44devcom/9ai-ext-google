#!/usr/bin/env bash
# Leaf JSON Schemas are the model. No live GCP.
# Default is check. --write rewrites derived schema/catalog.schema.json and
# schema/openapi.yaml. Example validation needs jsonschema, which this unit
# does not ship. If it is missing, the script exits with the install line.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="$(cd "$root/.." && pwd)"

mode=check
if [[ $# -gt 1 ]]; then
  echo "usage: bash schema/test-schema.sh [--write]" >&2
  exit 2
fi
case "${1:-}" in
  "") mode=check ;;
  --write) mode=write ;;
  *)
    echo "usage: bash schema/test-schema.sh [--write]" >&2
    exit 2
    ;;
esac

structural='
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
'

fail=0
count=0

while IFS= read -r f; do
  count=$((count + 1))
  if ! jq -e "$structural" "$f" >/dev/null; then
    echo "schema check failed: ${f#"$root"/}" >&2
    fail=1
  fi
done < <(find "$root" -name '*.schema.json' | sort)

if [[ "$fail" -ne 0 ]]; then
  exit 1
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

python3 - "$root" "$repo" "$tmp/catalog.json" "$tmp/openapi.yaml" <<'PY'
import copy
import json
import posixpath
import re
import sys
from pathlib import Path

schema_root = Path(sys.argv[1])
repo = Path(sys.argv[2]).resolve()
catalog_out = Path(sys.argv[3])
openapi_out = Path(sys.argv[4])
errors = []
id_prefix = "https://ext.google.44dev/schema/"
fallback_description = "Defined by the matching kind schema."
flag_re = re.compile(
    r"(?<![A-Za-z0-9-])--([a-z][a-z0-9]*(?:-[a-z0-9]+)*)(?![A-Za-z0-9-])"
)
exclude_sentence = re.compile(
    r"is refused|is always set|is not accepted|\bnot accepted\b"
)


def pointer_token(token):
    return token.replace("~", "~0").replace("/", "~1")


def child_pointer(pointer, token):
    esc = pointer_token(token)
    if pointer in ("", "#"):
        return "#/" + esc
    return pointer + "/" + esc


def unescape(token):
    return token.replace("~1", "/").replace("~0", "~")


def resolve_pointer(doc, pointer):
    if pointer in ("", "#"):
        return doc
    if not pointer.startswith("#/"):
        return None
    cur = doc
    for raw in pointer[2:].split("/"):
        tok = unescape(raw)
        if isinstance(cur, list):
            if not tok.isdigit() or int(tok) >= len(cur):
                return None
            cur = cur[int(tok)]
        elif isinstance(cur, dict):
            if tok not in cur:
                return None
            cur = cur[tok]
        else:
            return None
    return cur


def def_locations(pointer):
    # Every $defs entry a pointer refers to or passes through.
    # #/$defs/outer/$defs/inner -> both entries, not only the first name.
    if not pointer.startswith("#/"):
        return []
    parts = [unescape(part) for part in pointer[2:].split("/")]
    locations = []
    built = []
    i = 0
    while i < len(parts):
        built.append(parts[i])
        if parts[i] == "$defs" and i + 1 < len(parts):
            built.append(parts[i + 1])
            locations.append("#/" + "/".join(pointer_token(part) for part in built))
            i += 2
            continue
        i += 1
    return locations


def resolve_ref(current, ref, id_to_file):
    if ref.startswith("#"):
        pointer = "" if ref == "#" else ref
        return current, pointer
    if "://" in ref:
        base, _, frag = ref.partition("#")
        target = id_to_file.get(base)
        if target is None:
            return None
        return target, ("#" + frag) if frag else ""
    path, _, frag = ref.partition("#")
    base = posixpath.dirname(current)
    joined = posixpath.normpath(posixpath.join(base, path) if base else path)
    if joined.startswith("../") or joined == ".." or joined.startswith("/"):
        return None
    return joined, ("#" + frag) if frag else ""


def walk_refs(node, rel, container, pointer, found, defs):
    if isinstance(node, dict):
        if "$ref" in node:
            ref = node["$ref"]
            if not isinstance(ref, str) or ref == "":
                errors.append(f"bad $ref in {rel}{pointer}")
            else:
                found.append((container, rel, pointer, ref))
        raw_defs = node.get("$defs")
        if isinstance(raw_defs, dict):
            for name, sub in raw_defs.items():
                def_pointer = child_pointer(child_pointer(pointer, "$defs"), name)
                defs.add((rel, def_pointer))
                walk_refs(
                    sub,
                    rel,
                    ("def", rel, def_pointer),
                    def_pointer,
                    found,
                    defs,
                )
        for key, value in node.items():
            if key == "$defs":
                continue
            # examples and default are instances, not schemas.
            if key in ("examples", "default"):
                continue
            # oneOf in the catalog is derived. A stale entry must not
            # fail resolution or keep a file alive; drift handles it.
            if (
                rel == "catalog.schema.json"
                and key == "oneOf"
                and pointer in ("", "#")
            ):
                continue
            walk_refs(value, rel, container, child_pointer(pointer, key), found, defs)
    elif isinstance(node, list):
        for index, value in enumerate(node):
            walk_refs(value, rel, container, child_pointer(pointer, str(index)), found, defs)


def extract_function(text, name):
    match = re.search(rf"(?m)^{name}\(\)\s*\{{", text)
    if not match:
        return None
    depth = 1
    i = match.end()
    while i < len(text) and depth:
        char = text[i]
        if char == "{":
            depth += 1
        elif char == "}":
            depth -= 1
        i += 1
    if depth != 0:
        return None
    return text[match.end() : i - 1]


def camel(kebab):
    parts = kebab.split("-")
    return parts[0] + "".join(part[:1].upper() + part[1:] for part in parts[1:])


# Flags named in usage(), except --help and the placeholder --flag.
# A help function that usage() calls by name is part of that text.
# A flag the usage text marks as refused, always set, or not accepted is not
# an option. A flag that appears only inside backticks belongs to a nested
# command. --flag and --no-flag are one boolean when both are switches.
# gce/lib.sh and the Cloud Shell scripts define no usage() and are skipped.
# Option properties whose description does not start with "Flag --" are not
# flags (for example a positional stored on options).
function_cache = {}


def find_function(name):
    if name in function_cache:
        return function_cache[name]
    found = None
    for path in repo.rglob("*.sh"):
        if path.name.startswith("test-"):
            continue
        body = extract_function(path.read_text(), name)
        if body is None:
            continue
        if found is not None:
            function_cache[name] = None
            return None
        found = body
    function_cache[name] = found
    return found


def inline_called_help(text, body):
    seen = set()
    current = body
    call_re = re.compile(r"(?m)^[ \t]*([A-Za-z_][A-Za-z0-9_]*)[ \t]*$")
    for _ in range(5):
        def repl(match, seen=seen):
            name = match.group(1)
            if name in seen:
                return match.group(0)
            called = extract_function(text, name)
            if called is None:
                called = find_function(name)
            if called is None:
                return match.group(0)
            seen.add(name)
            return "\n" + called + "\n"
        updated = call_re.sub(repl, current)
        if updated == current:
            break
        current = updated
    return current


def usage_flags(body):
    body = re.sub(r"`[^`]*`", " ", body)
    found = set()
    for sentence in re.split(r"(?<=\.)\s+", body):
        if exclude_sentence.search(sentence):
            continue
        for name in flag_re.findall(sentence):
            if name in ("help", "flag"):
                continue
            found.add(name)
    return found


def switch_flags(body):
    return set(flag_re.findall(body))


def collapse(flags, switches):
    kept = set(flags)
    for flag in flags:
        if not flag.startswith("no-"):
            continue
        positive = flag[3:]
        if positive not in flags:
            continue
        both_switches = switches is None or (
            flag in switches and positive in switches
        )
        if both_switches:
            kept.discard(flag)
    return kept


docs = []
id_to_file = {}
for path in sorted(schema_root.rglob("*.schema.json")):
    rel = path.relative_to(schema_root).as_posix()
    try:
        schema = json.loads(path.read_text())
    except json.JSONDecodeError as exc:
        errors.append(f"invalid JSON: {rel}: {exc}")
        continue
    docs.append((rel, schema))
    schema_id = schema.get("$id")
    if isinstance(schema_id, str):
        id_to_file[schema_id] = rel
        if schema_id != id_prefix + rel:
            errors.append(f"$id does not match path: {rel}")

by_file = {rel: schema for rel, schema in docs}
found = []
all_defs = set()
for rel, schema in docs:
    walk_refs(schema, rel, ("file", rel), "", found, all_defs)

edges = []
for container, rel, pointer, ref in found:
    resolved = resolve_ref(rel, ref, id_to_file)
    if resolved is None or resolved[0] not in by_file:
        errors.append(f"unresolved $ref in {rel}{pointer}: {ref}")
        continue
    target, target_pointer = resolved
    if resolve_pointer(by_file[target], target_pointer) is None:
        errors.append(f"$ref pointer not found in {rel}{pointer}: {ref}")
        continue
    edges.append((container, target, def_locations(target_pointer)))

# Kind files are roots: the derived catalog references them even when the
# on-disk catalog is stale. Otherwise a new kind looks unreferenced and
# --write cannot add it.
kind_files = set()
for rel, schema in docs:
    kind = schema.get("properties", {}).get("kind", {}).get("const")
    if isinstance(kind, str):
        kind_files.add(rel)

used_files = {"catalog.schema.json"} | kind_files
used_defs = set()
changed = True
while changed:
    changed = False
    for container, target, locations in edges:
        if container[0] == "file":
            source_used = container[1] in used_files
        else:
            source_used = (container[1], container[2]) in used_defs
        if not source_used:
            continue
        if target not in used_files:
            used_files.add(target)
            changed = True
        for location in locations:
            if (target, location) not in used_defs:
                used_defs.add((target, location))
                changed = True

for rel, _schema in docs:
    if rel not in used_files:
        errors.append(f"unreferenced schema: {rel}")
for rel, def_pointer in sorted(all_defs):
    if (rel, def_pointer) not in used_defs:
        errors.append(f"unreferenced $def: {rel}{def_pointer}")

leaves = []
seen_kinds = {}
for rel, schema in docs:
    kind = schema.get("properties", {}).get("kind", {}).get("const")
    if not isinstance(kind, str):
        continue
    if kind in seen_kinds:
        errors.append(f"duplicate kind {kind} in {seen_kinds[kind]} and {rel}")
        continue
    seen_kinds[kind] = rel
    leaves.append((kind, rel, schema))

if not leaves:
    errors.append("no kind schemas found")

for rel, schema in docs:
    if not rel.startswith("script/"):
        continue
    path_const = schema.get("properties", {}).get("path", {}).get("const")
    if not isinstance(path_const, str):
        continue
    script = (repo / path_const).resolve()
    try:
        script.relative_to(repo)
    except ValueError:
        errors.append(f"script path escapes the repo: {rel} -> {path_const}")
        continue
    if not script.is_file():
        errors.append(f"script path missing: {rel} -> {path_const}")
        continue
    text = script.read_text()
    usage = extract_function(text, "usage")
    if usage is None:
        continue
    usage = inline_called_help(text, usage)
    switches = None
    switch_body = extract_function(text, "is_switch")
    if switch_body is not None:
        switches = switch_flags(switch_body)
    expected = {camel(flag) for flag in collapse(usage_flags(usage), switches)}
    options = schema.get("properties", {}).get("options", {})
    option_props = {}
    if isinstance(options, dict) and isinstance(options.get("properties"), dict):
        option_props = options["properties"]
    actual = {
        name
        for name, spec in option_props.items()
        if isinstance(spec, dict)
        and isinstance(spec.get("description"), str)
        and spec["description"].startswith("Flag --")
    }
    missing = sorted(expected - actual)
    extra = sorted(actual - expected)
    if missing or extra:
        detail = [f"usage flags mismatch: {rel} ({path_const})"]
        if missing:
            detail.append("  in usage(), missing from options: " + ", ".join(missing))
        if extra:
            detail.append("  in options, missing from usage(): " + ", ".join(extra))
        errors.append("\n".join(detail))


def validate_examples(catalog_schema):
    try:
        from jsonschema import Draft202012Validator
        from jsonschema.exceptions import ValidationError
        from referencing import Registry, Resource
    except ImportError:
        sys.stderr.write("python3 -m pip install --user 'jsonschema>=4.18'\n")
        return False

    # The on-disk catalog oneOf can point at a kind that was just added or
    # removed. Validate the catalog example against the derived union.
    def live_schema(rel, schema):
        if rel == "catalog.schema.json":
            return catalog_schema
        return schema

    registry = Registry()
    for _rel, schema in docs:
        schema = live_schema(_rel, schema)
        schema_id = schema.get("$id")
        if not isinstance(schema_id, str):
            continue
        resource = Resource.from_contents(schema)
        registry = registry.with_resource(schema_id, resource)
        file_uri = (schema_root / _rel).resolve().as_uri()
        registry = registry.with_resource(file_uri, resource)

    def walk(node, rel, schema_id, pointer):
        if isinstance(node, dict):
            if "examples" in node:
                examples = node["examples"]
                if not isinstance(examples, list):
                    errors.append(f"examples is not an array: {rel}{pointer}")
                else:
                    ref = schema_id if pointer in ("", "#") else schema_id + pointer
                    validator = Draft202012Validator({"$ref": ref}, registry=registry)
                    for index, example in enumerate(examples):
                        try:
                            validator.validate(example)
                        except ValidationError as exc:
                            where = exc.json_path or "$"
                            errors.append(
                                f"example failed: {rel}{pointer} examples[{index}] at {where}: {exc.message}"
                            )
                        except Exception as exc:
                            errors.append(
                                f"example failed: {rel}{pointer} examples[{index}]: {exc}"
                            )
            for key, value in node.items():
                if key == "examples":
                    continue
                walk(value, rel, schema_id, child_pointer(pointer, key))
        elif isinstance(node, list):
            for index, value in enumerate(node):
                walk(value, rel, schema_id, child_pointer(pointer, str(index)))

    for rel, schema in docs:
        schema = live_schema(rel, schema)
        schema_id = schema.get("$id")
        if isinstance(schema_id, str):
            walk(schema, rel, schema_id, "")
    return True


catalog = copy.deepcopy(by_file["catalog.schema.json"])
descriptions = {}
for _kind, _rel, schema in leaves:
    for name, spec in schema.get("properties", {}).items():
        descriptions.setdefault(name, []).append(
            spec.get("description") if isinstance(spec, dict) else None
        )
old_props = catalog.get("properties", {})
new_props = {}
for name in sorted(descriptions):
    values = descriptions[name]
    if name in old_props and isinstance(old_props[name], dict):
        prop = copy.deepcopy(old_props[name])
    else:
        agreed = values[0] if values and all(value == values[0] for value in values) else None
        if not isinstance(agreed, str) or agreed == "":
            agreed = fallback_description
        prop = {"description": agreed}
    if name == "kind":
        prop["enum"] = sorted(seen_kinds)
    new_props[name] = prop
catalog["properties"] = new_props
catalog["oneOf"] = [
    {"$ref": rel} for _kind, rel, _schema in sorted(leaves, key=lambda item: item[1])
]

ref_broken = any(
    error.startswith(("unresolved $ref", "bad $ref", "$ref pointer"))
    for error in errors
)
examples_ok = True if ref_broken else validate_examples(catalog)

catalog_out.write_text(json.dumps(catalog, indent=2, ensure_ascii=False) + "\n")

openapi = ["openapi: 3.1.0", "info:", "  title: GCP object catalog", '  version: "0"', "  description: Derived from the leaf JSON Schemas. No HTTP paths.", "components:", "  schemas:", "    Catalog:", "      $ref: catalog.schema.json"]
for kind, rel, _schema in sorted(leaves, key=lambda item: item[0]):
    openapi.append(f"    {kind}:")
    openapi.append(f"      $ref: {rel}")
openapi.append("")
openapi_out.write_text("\n".join(openapi))

if errors or not examples_ok:
    for error in errors:
        print(error, file=sys.stderr)
    sys.exit(1)
PY

jq . "$tmp/catalog.json" > "$tmp/catalog.pretty.json"

if ! jq -e "$structural" "$tmp/catalog.pretty.json" >/dev/null; then
  echo "derived catalog failed structural check" >&2
  exit 1
fi

if [[ "$mode" == write ]]; then
  cp "$tmp/catalog.pretty.json" "$root/catalog.schema.json"
  cp "$tmp/openapi.yaml" "$root/openapi.yaml"
fi

drift=0
if ! cmp -s "$tmp/catalog.pretty.json" "$root/catalog.schema.json"; then
  echo "schema/catalog.schema.json does not match derived output. Run: bash schema/test-schema.sh --write" >&2
  diff -u "$root/catalog.schema.json" "$tmp/catalog.pretty.json" >&2 || true
  drift=1
fi
if [[ ! -f "$root/openapi.yaml" ]]; then
  echo "schema/openapi.yaml does not match derived output. Run: bash schema/test-schema.sh --write" >&2
  diff -u /dev/null "$tmp/openapi.yaml" >&2 || true
  drift=1
elif ! cmp -s "$tmp/openapi.yaml" "$root/openapi.yaml"; then
  echo "schema/openapi.yaml does not match derived output. Run: bash schema/test-schema.sh --write" >&2
  diff -u "$root/openapi.yaml" "$tmp/openapi.yaml" >&2 || true
  drift=1
fi
if [[ "$drift" -ne 0 ]]; then
  exit 1
fi

echo "ok ${count} schemas"
