# AGENTS.md

Map: [README.md](README.md). Task router: [CONTRIBUTING.md](CONTRIBUTING.md).

Work stays in this checkout root. Do not edit `/home/x/dev/44dev-v7`.

## Object model

This section always applies in this checkout.

Start with a JSON Schema for the data object or the script invocation before changing code.

Constrain the schema with rules (`type`, `const`, `enum`, `pattern`, `required`, `additionalProperties: false`, `if` / `then`). Use prose only for what a rule cannot say.

Add a subschema (`$defs` or a file) only when something else `$ref`s it.

Put examples on the schema. They are the tests, or a demonstration when that is all they are.

Run `bash schema/test-schema.sh`. After a new kind or top-level property, run `bash schema/test-schema.sh --write`.
