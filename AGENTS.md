# AGENTS.md

Map: [README.md](README.md). Task router: [CONTRIBUTING.md](CONTRIBUTING.md).

Work stays in this checkout root. Do not edit `/home/x/dev/44dev-v7`.

## Operator scripts

Before adding or changing an operator `*.sh`, read [`.cursor/skills/cli-for-agents/SKILL.md`](.cursor/skills/cli-for-agents/SKILL.md) and [`.cursor/rules/scripts.mdc`](.cursor/rules/scripts.mdc).

- MUST inject in-unit script and data paths as flags. Precedence is flag, then the existing environment variable, then the default. `--help` states the default.
- MUST include Examples on `--help`. A missing input exits with one correct invocation.
- MUST accept `--dry-run` on mutating commands.
- Dialog is the TTY fallback. `--list` or the child script is the agent path.
- A new flag is an optional property on the matching `schema/script/` file.

## Object model

This section always applies in this checkout.

Start with a JSON Schema for the data object or the script invocation before changing code.

Constrain the schema with rules (`type`, `const`, `enum`, `pattern`, `required`, `additionalProperties: false`, `if` / `then`). Use prose only for what a rule cannot say.

Add a subschema (`$defs` or a file) only when something else `$ref`s it.

Put examples on the schema. They are the tests, or a demonstration when that is all they are.

Run `bash schema/test-schema.sh`. After a new kind or top-level property, run `bash schema/test-schema.sh --write`.
