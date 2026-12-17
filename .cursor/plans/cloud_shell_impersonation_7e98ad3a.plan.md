---
name: Cloud Shell impersonation
overview: When org policy blocks service account keys, Cloud Shell bootstrap will set `auth/impersonate_service_account` on the Owner SA in the current gcloud config, instead of only printing the command. Other machines still get the printed steps.
todos:
  - id: iam-set
    content: In iam.sh, when CLOUD_SHELL=true and keys are blocked, run gcloud config set auth/impersonate_service_account after the TokenCreator grant
    status: pending
  - id: status-docs
    content: Update cloudshell-ready status, tutorial, README, print file, usage, CONTRACT, and changelog
    status: pending
  - id: tests
    content: Assert config set only under CLOUD_SHELL in test-iam.sh and the new ready status in test-cloudshell-ready.sh
    status: pending
isProject: false
---

# Apply impersonation in Cloud Shell

When key creation is blocked, [`gce/iam.sh`](gce/iam.sh) already creates `nineai-remote-owner`, grants `roles/owner`, grants the active login `roles/iam.serviceAccountTokenCreator`, and prints `gcloud config set auth/impersonate_service_account` on stderr. It never runs that command. [`gce/tutorial.md`](gce/tutorial.md) still says the Cloud Shell session keeps using the user login directly.

Cloud Shell sets `CLOUD_SHELL=true`. Gate the config change on that variable so a laptop or CI run keeps print-only behavior.

## Behavior

In the blocked branch of `cmd_ensure_owner_sa`, after `grant_impersonation_for_active_principal` succeeds:

- If `CLOUD_SHELL` is `true`, run `gcloud config set auth/impersonate_service_account "$email" --quiet` and print `impersonation_set=${email}` on stderr.
- Then print the existing copy-paste block (still needed on another machine: `gcloud auth login`, then the same config set, or re-run `./cloudshell-ready.sh`).

Do this only after the Owner binding and TokenCreator grant. Later lines in that function are echoes, so the rest of this invocation still runs as the user. The setting is stored in the Cloud Shell gcloud config, so the next `gcloud` command in this session and later Cloud Shell sessions impersonates the Owner SA. The user login remains the account that can mint those tokens.

[`gce/cloudshell-ready.sh`](gce/cloudshell-ready.sh) status when there is no key file:

- `CLOUD_SHELL=true`: `ready: this session impersonates the owner service account`
- otherwise: keep `ready: impersonation commands are on stderr`

[`console/run.sh`](console/run.sh) stays key-file / `GCP_CREDENTIALS_JSON` only.

## Docs

- [`gce/tutorial.md`](gce/tutorial.md) “Keys blocked by org policy”: say Cloud Shell runs the config set for this session. Keep the other-machine and laptop/CI key steps.
- [`gce/README.md`](gce/README.md) blocked-key section and [`gce/cloudshell-print.txt`](gce/cloudshell-print.txt): one sentence that Cloud Shell applies the setting.
- [`gce/iam.sh`](gce/iam.sh) `usage()`: same fact.
- [`.cursor/rules/CONTRACT.mdc`](.cursor/rules/CONTRACT.mdc) Provides line: Cloud Shell also sets session impersonation.
- [`CHANGELOG.md`](CHANGELOG.md) `[Unreleased]`: one Changed bullet.

## Tests (no live GCP)

- [`gce/test-iam.sh`](gce/test-iam.sh): stub `gcloud` logs `config set` arguments. Without `CLOUD_SHELL`, the log has `set project` and no impersonate set; stderr still contains `impersonate_service_account`. With `CLOUD_SHELL=true`, the log contains `config set auth/impersonate_service_account nineai-remote-owner@stub-project.iam.gserviceaccount.com`.
- [`gce/test-cloudshell-ready.sh`](gce/test-cloudshell-ready.sh): `CLOUD_SHELL=true` and `BOOT_MODE=impersonate` expects the new ready status line. The existing impersonate case stays on the stderr message.
