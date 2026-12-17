# GCP object model

JSON Schema draft 2020-12 descriptions of the objects this checkout creates or
configures, and of the operator scripts that create them. The files do not
call `gcloud`. A script schema is the invocation: path, command, positionals,
and named options. It is not the GCP object the script creates. Flags that
scripts pass through without naming are not fields.

`$id` values use `https://ext.google.44dev/schema/...`. Cross-file links are
relative `$ref`s. Each object schema sets `additionalProperties` to false,
gives every property a description, and includes one example. Kind strings and
required properties are stable.

`schema/catalog.schema.json` is the derived union of the leaf kinds: the
`kind` enum, the `oneOf` `$ref`s, and the top-level property index.
`schema/openapi.yaml` is derived the same way. Check with
`bash schema/test-schema.sh`. After a new kind or top-level property, run
`bash schema/test-schema.sh --write`.

Cloud Shell is not its own kind. `gce/cloudshell-bootstrap.sh` is a project
plus the owner service account and its key mode.

Secret values and private keys are not stored here. The service-account
key example uses the placeholder `not-stored`, not key bytes. Console examples
point at a credentials file.

## Resources

| Kind | File |
|---|---|
| `gcp.compute.network` | [resource/network.schema.json](resource/network.schema.json) |
| `gcp.compute.address` | [resource/address.schema.json](resource/address.schema.json) |
| `gcp.compute.firewall` | [resource/firewall.schema.json](resource/firewall.schema.json) |
| `gcp.compute.disk` | [resource/disk.schema.json](resource/disk.schema.json) |
| `gcp.compute.instance` | [resource/instance.schema.json](resource/instance.schema.json) |
| `gcp.iam.serviceAccount` | [resource/service-account.schema.json](resource/service-account.schema.json) |
| `gcp.iam.serviceAccountKey` | [resource/service-account-key.schema.json](resource/service-account-key.schema.json) |
| `gcp.iam.binding` | [resource/iam-binding.schema.json](resource/iam-binding.schema.json) |
| `gcp.serviceusage.api` | [resource/enabled-api.schema.json](resource/enabled-api.schema.json) |
| `gcp.storage.bucket` | [resource/storage-bucket.schema.json](resource/storage-bucket.schema.json) |
| `gcp.run.service` | [resource/cloud-run-service.schema.json](resource/cloud-run-service.schema.json) |
| `gcp.appengine.application` | [resource/app-engine.schema.json](resource/app-engine.schema.json) |
| `gcp.appengine.service` | [resource/app-engine-service.schema.json](resource/app-engine-service.schema.json) |
| `gcp.functions.function` | [resource/cloud-function.schema.json](resource/cloud-function.schema.json) |
| `gcp.pubsub.topic` | [resource/pubsub-topic.schema.json](resource/pubsub-topic.schema.json) |
| `gcp.pubsub.subscription` | [resource/pubsub-subscription.schema.json](resource/pubsub-subscription.schema.json) |
| `gcp.secretmanager.secret` | [resource/secret.schema.json](resource/secret.schema.json) |
| `gcp.secretmanager.version` | [resource/secret-version.schema.json](resource/secret-version.schema.json) |
| `gcp.cloudbuild.build` | [resource/cloud-build.schema.json](resource/cloud-build.schema.json) |

Shared field shapes live in [common/defs.schema.json](common/defs.schema.json).

## Workspace

Operator objects composed by the scripts, distinct from a single GCP resource.

| Kind | File |
|---|---|
| `gcp.workspace.project` | [workspace/project.schema.json](workspace/project.schema.json) |
| `gcp.workspace.projectBootstrap` | [workspace/project-bootstrap.schema.json](workspace/project-bootstrap.schema.json) |
| `gcp.workspace.console` | [workspace/console.schema.json](workspace/console.schema.json) |
| `gcp.artifactregistry.host` | [workspace/registry-host.schema.json](workspace/registry-host.schema.json) |
| `gcp.artifactregistry.image` | [workspace/artifact-image.schema.json](workspace/artifact-image.schema.json) |
| `gcp.workspace.sshVps` | [workspace/ssh-vps.schema.json](workspace/ssh-vps.schema.json) |

## Roles

A role is the part that turns an instance into a service. It records listen
ports, image family, and access settings. It does not contain install steps.
`gce/ssh-vps.sh` creates the VM and does not install software.

| Kind | File |
|---|---|
| `gcp.role.ssh` | [role/ssh.schema.json](role/ssh.schema.json) |
| `gcp.role.sql` | [role/sql.schema.json](role/sql.schema.json) |
| `gcp.role.rdp` | [role/rdp.schema.json](role/rdp.schema.json) |
| `gcp.role.git` | [role/git.schema.json](role/git.schema.json) |

[workload.schema.json](workload.schema.json) is `gcp.workload`: one instance
plus at least one role. An SSH role requires `instance.imageProject`
`debian-cloud`. An RDP role or a SQL Server role requires `windows-cloud`.

## Scripts

An invocation of an operator script. `path` is the repo-relative file.
`command` is a subcommand or a `gce/lib.sh` function. `arguments` are
positionals. `options` holds named flags and, where a script has no flags,
the environment inputs it reads. A script schema's `options` include every
in-unit path the script accepts, and those flags are optional. `--flag` and
`--no-flag` are one boolean. Repeatable flags are arrays.

| Kind | File |
|---|---|
| `gcp.script.install` | [script/install.schema.json](script/install.schema.json) |
| `gcp.script.run` | [script/run.schema.json](script/run.schema.json) |
| `gcp.script.export` | [script/export.schema.json](script/export.schema.json) |
| `gcp.script.configureDocker` | [script/configure-docker.schema.json](script/configure-docker.schema.json) |
| `gcp.script.pull` | [script/pull.schema.json](script/pull.schema.json) |
| `gcp.script.push` | [script/push.schema.json](script/push.schema.json) |
| `gcp.script.tag` | [script/tag.schema.json](script/tag.schema.json) |
| `gcp.script.menu` | [script/menu.schema.json](script/menu.schema.json) |
| `gcp.script.initialize` | [script/initialize.schema.json](script/initialize.schema.json) |
| `gcp.script.storage` | [script/storage.schema.json](script/storage.schema.json) |
| `gcp.script.secrets` | [script/secrets.schema.json](script/secrets.schema.json) |
| `gcp.script.pubsub` | [script/pubsub.schema.json](script/pubsub.schema.json) |
| `gcp.script.cloudRun` | [script/cloudrun.schema.json](script/cloudrun.schema.json) |
| `gcp.script.functions` | [script/functions.schema.json](script/functions.schema.json) |
| `gcp.script.appEngine` | [script/appengine.schema.json](script/appengine.schema.json) |
| `gcp.script.cloudBuild` | [script/cloudbuild.schema.json](script/cloudbuild.schema.json) |
| `gcp.script.compute` | [script/compute.schema.json](script/compute.schema.json) |
| `gcp.script.sshVps` | [script/ssh-vps.schema.json](script/ssh-vps.schema.json) |
| `gcp.script.iam` | [script/iam.schema.json](script/iam.schema.json) |
| `gcp.script.gceLib` | [script/gce-lib.schema.json](script/gce-lib.schema.json) |
| `gcp.script.cloudshellReady` | [script/cloudshell-ready.schema.json](script/cloudshell-ready.schema.json) |
| `gcp.script.cloudshellBootstrap` | [script/cloudshell-bootstrap.schema.json](script/cloudshell-bootstrap.schema.json) |
| `gcp.script.cloudshellStart` | [script/cloudshell-start.schema.json](script/cloudshell-start.schema.json) |
