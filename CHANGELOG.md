# Changelog

History for `.project/packages/ext/google` (console-only; no Python distribution).

Daily work goes under `[Unreleased]`. A workspace release requires that section to have no list items. Promote it to a new `MAJOR.MINOR.PATCH` heading when this unit ships.

Do not recap other units here.

## [Unreleased]

### Changed

- When org policy blocks service account keys, Cloud Shell sets
  `auth/impersonate_service_account` on the Owner service account for the
  current gcloud config. A laptop or CI run still only prints that command.
- `console/free_tier/menu.sh` sizes each dialog from the current terminal
  window. Question defaults come from that script's `--help`.
- Console image base is `debian:13-slim`. `console/scripts/install.sh` installs
  `google-cloud-cli` in that image and on a Debian or Ubuntu host.
  `gce/cloudshell-ready.sh` runs the installer only when `gcloud` is missing.
- Open in Cloud Shell uses `cloudshell_tutorial=tutorial.md` (workspace-relative,
  same rule as the print file). `cloudshell_open` joins that path onto
  workspace `gce`; `gce/tutorial.md` looked for `gce/gce/tutorial.md`.
  The console README no longer links to private 44gcp.
- `gce/iam.sh ensure-owner-sa` succeeds when org policy blocks service account
  keys: grants `roles/iam.serviceAccountTokenCreator` to the active principal
  and prints `gcloud` impersonation instructions instead of failing bootstrap.
- `gce_ensure_instance` create path disables shielded vTPM and Integrity
  Monitoring (`--no-shielded-vtpm`, `--no-shielded-integrity-monitoring`).
- GCP-002: compose path reachability is for operators / `core/vault`
  projection (no retired cloud backend package).

### Added

- JSON Schema for operator scripts and their named options under `schema/script/`.
  Each kind is `gcp.script.*`. Unnamed flags a script forwards stay out of the schema.
- `console/free_tier/menu.sh` selects free_tier scripts with checkboxes
  (Run, Run All) and edits each script's questions in one inputmenu.
  Option catalog: `console/free_tier/menu_options.sh`.
- Always Free create scripts under `console/free_tier/` for Secret Manager,
  Pub/Sub, Cloud Run (request-based billing), 1st-gen Cloud Run functions,
  and App Engine Standard. `storage.sh` and `compute.sh` help text states
  the rest of those free allowances. Tests: `console/free_tier/test-free-tier.sh`.
- `gce/ssh-vps.sh` create/reuse Debian GCE VM + static IP + TCP 22 (optional
  `--extra-ports`, `--ssh-pubkey`). No startup-script. If host has no
  `gcloud`, wraps `console/run.sh` (Docker console). Tests: `gce/test-ssh-vps.sh`.
- `console/run.sh` one-shot GCP CLI in `hahu-gcp-console:local`. Host gcloud
  is not required. Tests: `console/test-run.sh`.

- `gce/cloudshell-ready.sh` on Editor `folderOpen`: chmod, open `tutorial.md`,
  then owner bootstrap. If that panel is empty, the only command in `gce/` is
  `./cloudshell-ready.sh`. Tests: `gce/test-cloudshell-ready.sh`.
- Open in Cloud Shell opens workspace `gce`, which auto-runs
  `gce/cloudshell-ready.sh` via `.vscode/tasks.json` `folderOpen`
  (that script runs `gce/cloudshell-bootstrap.sh`).
- Open in Cloud Shell button (workspace `gce`) on root README and
  `gce/README.md`.
- `gce/iam.sh` to enable APIs, create/reuse `nineai-remote-owner` service
  account, grant `roles/owner`, and write a gitignored key JSON for remote
  `gcloud` manage (`ensure-owner-sa`, `show`, `grant-owner`, `enable-apis`).
- `gce/lib.sh` idempotent GCE ensure/delete helpers for Cloud Shell deploy
  callers (`gce_ensure_network`, `gce_ensure_address`, `gce_ensure_firewall`,
  `gce_ensure_instance`, matching `gce_delete_*`).
- Unit `.rules/RULES.md` / `.rules/CONTRACT.md`, root README, and changelog
  for the console-only GCP façade (EXT-004).

### Deprecated

### Removed

### Fixed

- Owner SA id is `nineai-remote-owner` (GCP rejects ids that start with a
  digit, so `9ai-remote-owner` never created and no key JSON was written).

### Security
