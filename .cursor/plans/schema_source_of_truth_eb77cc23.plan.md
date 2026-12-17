---
name: Schema source of truth
overview: Make the leaf JSON Schemas the only model for data and script invocations. A deterministic script will validate them (including examples), refresh the derived catalog and OpenAPI, and agent instructions will require starting from those schemas.
todos:
  - id: checker
    content: "Extend schema/test-schema.sh: refs, unused subschemas, catalog drift, usage() flags, example validation, --write for catalog union and openapi.yaml"
    status: pending
  - id: docs
    content: Update AGENTS.md, schema/README.md, .rules/RULES.md, and .rules/CONTRACT.md so agents start from schemas and treat catalog and OpenAPI as derived
    status: pending
  - id: ci
    content: Run the schema check in GitHub and GitLab CI with jsonschema installed for that job
    status: pending
isProject: false
---

# Schemas as the source of truth

Leaf files under [schema/](schema/) stay hand-written. [schema/catalog.schema.json](schema/catalog.schema.json) is a hand-maintained union today: a flat property index, a `kind` enum, and `oneOf` `$ref`s. [schema/test-schema.sh](schema/test-schema.sh) only checks shape with `jq` (draft, `$id`, `additionalProperties: false`, descriptions, examples present). It does not evaluate examples, resolve `$ref`s, or notice an unused `$def` or a catalog that drifted from the leaves.

Derived files are regenerated. Leaf property order and wording stay as written.

```mermaid
flowchart LR
  leaves["Leaf schemas resource workspace role script defs workload"]
  script["schema/test-schema.sh"]
  catalog["catalog.schema.json kind enum oneOf property index"]
  openapi["schema/openapi.yaml"]
  leaves --> script
  script --> catalog
  script --> openapi
  script --> examples["Each examples entry validates"]
```

## Checker

Extend [schema/test-schema.sh](schema/test-schema.sh). Default is check. `--write` rewrites derived files. Still no live GCP.

Package-free `jq` checks stay, and gain:

- Every `$ref` (including inside `$defs`) resolves to a file and pointer that exist.
- Every `$defs` entry and every schema file is referenced by something that is used. [schema/common/defs.schema.json](schema/common/defs.schema.json) stays because its own properties `$ref` its `$defs`, and other files `$ref` those defs. An unreferenced file or `$def` fails.
- Each `*.schema.json` with `properties.kind.const` is a kind. `defs.schema.json` is not a kind.
- Catalog `kind` enum, `oneOf` `$ref`s, and top-level property names match the leaves. A property used by no leaf fails. A leaf property missing from the catalog fails.
- For each [schema/script/](schema/script/) schema whose `path` file defines `usage()`, flags named there (not `--help`) match `options` properties. Kebab-case maps to camelCase. `--flag` and `--no-flag` are one boolean. `gce/lib.sh` and the Cloud Shell scripts have no `usage()` and stay out of this comparison. The script reports mismatches. It does not invent fields from bash.

Example validation uses Python `jsonschema` (Draft 2020-12) with a registry of every local `$id` and relative `$ref`. This is a check-only tool. The unit still ships no Python package. If the library is missing, the script exits with the install line: `python3 -m pip install --user 'jsonschema>=4.18'`. Every `examples` entry must validate against its schema. Examples are the test cases.

`--write` rebuilds, in stable order:

- Catalog `kind` enum (sorted) and `oneOf` (sorted by `$ref`).
- Catalog `properties`: keep an existing description; add a missing key using the leaf description when every leaf agrees, otherwise `Defined by the matching kind schema.`; drop keys no leaf uses.
- [schema/openapi.yaml](schema/openapi.yaml): OpenAPI 3.1, no HTTP paths, `components.schemas` `$ref` the catalog and each kind file. Names are the kind strings. The schemas are not translated, so OpenAPI cannot become a second model.

Check fails when either derived file differs from what `--write` would emit.

## Agent instructions

[AGENTS.md](AGENTS.md) gains a short object-model section, always on for this checkout:

- Start with a JSON Schema for the data object or the script invocation before changing code.
- Constrain with rules (`type`, `const`, `enum`, `pattern`, `required`, `additionalProperties: false`, `if` / `then`). Prose only for what a rule cannot say.
- Add a subschema (`$defs` or a file) only when something else `$ref`s it.
- Put examples on the schema. They are the tests, or a demonstration when that is all they are.
- Run `bash schema/test-schema.sh`, and `--write` after a new kind or top-level property.

[schema/README.md](schema/README.md) states that the catalog union and `openapi.yaml` are derived, and points at the same command.

[.rules/RULES.md](.rules/RULES.md) gets a short GCP-004: leaf schemas are the model; the catalog union and OpenAPI are derived by `schema/test-schema.sh`. [.rules/CONTRACT.md](.rules/CONTRACT.md) notes those two artifacts are generated and are not a second contract. Kind strings and required properties stay the stable surface they already are.

## CI

Run `bash schema/test-schema.sh` from [.github/workflows/ci.yml](.github/workflows/ci.yml) and [.gitlab/ci/ci.yml](.gitlab/ci/ci.yml), after installing `jsonschema` for that job only.
