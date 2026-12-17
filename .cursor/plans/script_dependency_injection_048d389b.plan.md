---
name: Script dependency injection
overview: Make every in-repo script and data file a script uses overridable by a flag (default stays today’s path), close the agent-CLI gaps, and put those rules where agents load them automatically.
todos:
  - id: rule
    content: "Add GCP-004, an always-on AGENTS.md section, a shell-scoped scripts.mdc, and enable automatic loading of the CLI skill"
    status: pending
  - id: inject
    content: Add path flags and pre-source scans on free_tier, img, menu, ssh-vps, cloudshell, and run.sh
    status: pending
  - id: cli
    content: Add --help examples, actionable errors, --list, --dry-run, and flag-over-env notes from the CLI review
    status: pending
  - id: schema-tests
    content: Update script schemas and unit tests; run the no-GCP shell tests
    status: pending
isProject: false
---

# Injectable script paths and agent CLIs

New rule GCP-004 in [`.cursor/rules/RULES.mdc`](.cursor/rules/RULES.mdc): when an operator script reads a file or runs another script in this unit, that path is a named flag. Default is the path used today. Precedence is flag, then the existing environment variable, then the default. `--help` states the default. GCP-003 still applies: a flag in `usage()` is an optional schema property. Adding one is allowed by [`.cursor/rules/CONTRACT.mdc`](.cursor/rules/CONTRACT.mdc).

## Agent instructions

[`.cursor/rules/RULES.mdc`](.cursor/rules/RULES.mdc) has no frontmatter, so it is not loaded on its own. [`.cursor/skills/cli-for-agents/SKILL.md`](.cursor/skills/cli-for-agents/SKILL.md) sets `disable-model-invocation: true`, so an agent does not read it unless someone names the skill. Agents in this checkout do see [AGENTS.md](AGENTS.md) every turn. The instruction layer uses those facts.

- [AGENTS.md](AGENTS.md) gains a short Operator scripts section, always on. Before adding or changing an operator `*.sh`, read the CLI skill and the shell rule. The section states the same MUSTs in a few lines: inject in-unit script and data paths as flags; flag over env over default; `--help` Examples; a missing input exits with one correct invocation; mutating commands have `--dry-run`; dialog is the TTY fallback and `--list` or the child script is the agent path; a new flag is an optional property on the matching [schema/script/](schema/script/) file. Keep this beside any later object-model section. Do not replace that section.
- New [`.cursor/rules/scripts.mdc`](.cursor/rules/scripts.mdc), under 50 lines, `alwaysApply: false`, globs `**/*.sh` and `schema/script/**/*.json`. It restates GCP-004 and the CLI checklist with one good and one bad invocation, and points at the skill for the rest. It attaches when those files are in context.
- [CONTRIBUTING.md](CONTRIBUTING.md) gains one router row: change an operator script, go to `.cursor/rules/scripts.mdc`.
- [schema/README.md](schema/README.md) Scripts section says a script schema’s `options` include every in-unit path the script accepts, and that those flags are optional.
- Remove `disable-model-invocation` from the CLI skill. Widen its description so it loads when editing shell CLIs, `--help`, or script flags. Leave the skill body generic. Unit-specific MUSTs stay in AGENTS.md and `scripts.mdc`.

Out of scope for injection: `gcloud`, `docker`, `dialog`, `apt`, and other external tools; test runners (`test-*.sh`, [`schema/test-schema.sh`](schema/test-schema.sh)); turning libraries into CLIs. [`console/scripts/entrypoint.sh`](console/scripts/entrypoint.sh) keeps argv as the command it execs. Its key path is `GCP_KEY_FILE` (default `/secrets/gcp-key.json`), and it also accepts `GCP_CREDENTIALS_FILE` when `GCP_CREDENTIALS_JSON` is unset, because a flag would steal the forwarded command.

Sourced files are chosen before `source`, with a short argv pre-scan. Other flags are parsed in the existing `while` loop. Unknown flags stay rejected (or forwarded to gcloud, where that is already the contract).

```mermaid
flowchart LR
  argv["argv flags"]
  env["existing env"]
  defaultPath["sibling default path"]
  script["operator script"]
  argv --> script
  env --> script
  defaultPath --> script
```

## Paths to inject

- [`console/scripts/img/_common.sh`](console/scripts/img/_common.sh) callers (free_tier scripts and `img/*.sh`): `--lib` for `_common.sh`. After source, shared helper consumes `--compose-file`, `--credentials-file`, and `--export-script` (defaults: `console/docker-compose.yml`, repo `gcp.json`, [`console/scripts/export.sh`](console/scripts/export.sh)). `run_gcp` and `ensure_credentials` use those variables. Credential order stays JSON env, then the flag file, then `console/.env`, then the default `gcp.json`.
- [`console/scripts/img/push.sh`](console/scripts/img/push.sh) and [`pull.sh`](console/scripts/img/pull.sh): `--configure-script` (default `configure-docker.sh` next to the script).
- [`console/free_tier/menu.sh`](console/free_tier/menu.sh): `--options` (default `menu_options.sh`).
- [`gce/ssh-vps.sh`](gce/ssh-vps.sh): `--lib` and `--console-run` (defaults `gce/lib.sh` and [`console/run.sh`](console/run.sh)). The console re-exec still rewrites `--ssh-pubkey` the same way.
- [`gce/cloudshell-ready.sh`](gce/cloudshell-ready.sh): `--tutorial`, `--install`, `--bootstrap`. `--launch-tutorial` wins over `LAUNCH_TUTORIAL`.
- [`gce/cloudshell-bootstrap.sh`](gce/cloudshell-bootstrap.sh): `--iam` (default `./iam.sh`). Remaining args still forward to `ensure-owner-sa`.
- [`gce/cloudshell-start.sh`](gce/cloudshell-start.sh): `--ready`, `--repo-slug`, `--repo-https`, `--dest`, `--launch-tutorial`. Each wins over `REPO_SLUG`, `REPO_HTTPS`, `DEST`, `LAUNCH_TUTORIAL`. `--token-file` (or `GH_TOKEN`) supplies the GitHub token. A hidden `read` runs only on a TTY when both are absent. A non-TTY with no token exits with the `gh auth login` example.
- [`console/run.sh`](console/run.sh): `--image`, `--credentials-file`, `--project`, `--workspace`. Flag wins over `GCP_CONSOLE_IMAGE`, `GCP_CREDENTIALS_FILE`, `GCP_PROJECT`, and the repo-root mount.

## CLI review

Checked every `*.sh` against [`.cursor/skills/cli-for-agents/SKILL.md`](.cursor/skills/cli-for-agents/SKILL.md). Fixes below. Left as they are: test runners; [`gce/lib.sh`](gce/lib.sh) and `_common.sh` (sourced libraries); gcloud passthrough flags already named on free_tier scripts; [`gce/ssh-vps.sh`](gce/ssh-vps.sh) dry-run and examples.

- Add `usage()` with Examples, and exit 0 on `--help`, for [`console/scripts/install.sh`](console/scripts/install.sh), [`gce/cloudshell-ready.sh`](gce/cloudshell-ready.sh), [`gce/cloudshell-bootstrap.sh`](gce/cloudshell-bootstrap.sh), and [`gce/cloudshell-start.sh`](gce/cloudshell-start.sh). Add an Examples block to [`gce/iam.sh`](gce/iam.sh), [`console/free_tier/initialize.sh`](console/free_tier/initialize.sh), and [`console/scripts/export.sh`](console/scripts/export.sh). `export.sh` gains `--file` and keeps the positional path.
- Errors name one working invocation: `iam.sh` `die`, cloudshell-start failures, and menu.sh when there is no TTY or `dialog` (`menu.sh --list`, plus one child-script example).
- [`console/free_tier/menu.sh`](console/free_tier/menu.sh) stays a dialog when a terminal exists. `--list` prints runnable script paths, one per line, and does not open dialog. Agents keep calling the child scripts directly.
- `--dry-run` prints the planned commands and does not call apt, docker, or gcloud: `install.sh`, `iam.sh` (bootstrap forwards it), `initialize.sh`, free_tier scripts, and `img/*.sh`. Shared `run_gcp` honors a dry-run switch set by the caller so `--dry-run` is not forwarded to gcloud. `initialize.sh` success prints `project`, `project_number`, and the bucket, plus one next command, and drops the full script catalog.
- `iam.sh` prints `sa_email=` on stdout. Key JSON stays the existing stdout body when a key is written. Help text for `run.sh` and cloudshell-start states flag-over-env precedence.

## Schemas and tests

Update the matching files under [`schema/script/`](schema/script/) with the new optional properties and one example that passes an injected path where that is the point of the flag. Kind strings, `path` consts, and existing required fields stay.

Update [`console/free_tier/test-free-tier.sh`](console/free_tier/test-free-tier.sh), [`console/test-run.sh`](console/test-run.sh), [`console/test-install.sh`](console/test-install.sh), [`gce/test-iam.sh`](gce/test-iam.sh), [`gce/test-ssh-vps.sh`](gce/test-ssh-vps.sh), and [`gce/test-cloudshell-ready.sh`](gce/test-cloudshell-ready.sh) for the new help text. Add one assertion each that `--lib`, `--bootstrap`, `--options`, and `--image` select the injected path or show up in `--help`. Run those unit tests. No live GCP.