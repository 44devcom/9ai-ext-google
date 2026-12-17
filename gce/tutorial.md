# 9ai-ext-google: Owner SA for remote manage

This tutorial runs after **Open in Cloud Shell**. `cloudshell-ready.sh` starts
with the workspace (no project picker): it selects an active GCP project,
creates or reuses `nineai-remote-owner`, and prints the key JSON (also written
to `./nineai-remote-owner.key.json`; do not commit).

If that panel is empty:

```bash
./cloudshell-ready.sh
```

If auto-clone failed (`terminal prompts disabled` on a private fork), the files
are not here yet:

```bash
gh auth login -p https -w && chmod 755 cloudshell-start.sh && ./cloudshell-start.sh
```

## Owner key

If the JSON is not in the terminal yet, run `./cloudshell-ready.sh` again.

Copy the JSON from the terminal, or download `nineai-remote-owner.key.json`.

## Keys blocked by org policy

If the log prints `key creation blocked by org policy`, your organization
disallows service account keys (`constraints/iam.disableServiceAccountKeyCreation`).
The Owner SA and `roles/owner` binding are still created; bootstrap grants your
active login `roles/iam.serviceAccountTokenCreator` on that SA and prints
`gcloud config set auth/impersonate_service_account ...` on stderr.

In Cloud Shell, bootstrap runs that config set for this session, so later
`gcloud` commands impersonate the Owner service account. Your user login
remains the account that can mint those tokens.
On another machine, run `gcloud auth login`, then follow the impersonation
block from ready (or re-run `./cloudshell-ready.sh`).

The Docker console (`console/run.sh`) still needs a key file or
`GCP_CREDENTIALS_JSON`; impersonation is for host `gcloud` only.

On a laptop or CI host (when keys are allowed):

```bash
gcloud auth activate-service-account --key-file=./nineai-remote-owner.key.json
```

Store the key in vault or a secrets manager. Revoke unused keys with
`gcloud iam service-accounts keys list` / `delete`.
