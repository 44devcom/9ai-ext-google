#!/usr/bin/env bash
set -euo pipefail

_lib_default="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../scripts/img/_common.sh"
_lib="$_lib_default"
_pick=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --lib)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "error: --lib requires a path" >&2
        echo "  --lib console/scripts/img/_common.sh" >&2
        exit 1
      fi
      _lib="$2"
      shift 2
      ;;
    --lib=*)
      _lib="${1#*=}"
      if [[ -z "$_lib" ]]; then
        echo "error: --lib requires a path" >&2
        echo "  --lib console/scripts/img/_common.sh" >&2
        exit 1
      fi
      shift
      ;;
    *)
      _pick+=("$1")
      shift
      ;;
  esac
done
# shellcheck disable=SC1090
# shellcheck source=../scripts/img/_common.sh
source "$_lib"
consume_injected_flags "${_pick[@]+"${_pick[@]}"}"
if [[ ${#INJECTED_ARGS[@]} -gt 0 ]]; then
  set -- "${INJECTED_ARGS[@]}"
else
  set --
fi
unset _lib _lib_default _pick

usage() {
  cat <<'EOF'
Usage:
  compute.sh NAME [NAME ...] [options]

Create Compute Engine instances. Every option is passed through to
`gcloud compute instances create`. Nothing is filled in for you.

Always Free covers 1 non-preemptible e2-micro, by time, in us-west1
(Oregon), us-central1 (Iowa), or us-east1 (South Carolina). Usage is
combined across those regions. It also covers 30 GB-months of standard
persistent disk (pd-standard) and 1 GB of North America egress per month
(excluding China and Australia). An external IPv4 is not included; it
incurs about $3.65 per month. Pass --no-address to skip it. GPUs and TPUs
are always billed. This script does not enforce that envelope.

Names and options may be mixed. Use either --flag=value or --flag value.
Repeatable flags (--create-disk, --disk, --local-ssd, --metadata, --tags,
--accelerator, --network-interface) may be given more than once.

Disk types (--boot-disk-type, or type= on --create-disk):
  pd-standard
  pd-balanced
  pd-ssd
  pd-extreme     also set --boot-disk-provisioned-iops
                 (or provisioned-iops= on --create-disk)
  hyperdisk-balanced, hyperdisk-extreme, hyperdisk-throughput, hyperdisk-ml
                 also set --boot-disk-provisioned-throughput
                 (or provisioned-throughput= on --create-disk)
  Any other type from `gcloud compute disk-types list` is accepted.
  Disk type, size, and IOPS are not checked here.

Boot disk:
  --boot-disk-type
  --boot-disk-size
  --boot-disk-interface          SCSI | NVME
  --boot-disk-device-name
  --boot-disk-auto-delete
  --no-boot-disk-auto-delete
  --boot-disk-provisioned-iops
  --boot-disk-provisioned-throughput
  --boot-disk-kms-key
  --boot-disk-kms-keyring
  --boot-disk-kms-location
  --boot-disk-kms-project

Other disks:
  --create-disk                  name, description, mode (ro|rw), image,
                                 image-family, image-project, size, type,
                                 device-name, provisioned-iops,
                                 provisioned-throughput, disk-resource-policy,
                                 auto-delete, architecture, storage-pool,
                                 interface, on-update-action, boot, kms-key,
                                 kms-project, kms-location, kms-keyring,
                                 source-snapshot, confidential-compute,
                                 replica-zones
  --disk                         name, mode, boot, device-name, auto-delete,
                                 force-attach, interface, scope
  --local-ssd                    device-name, interface, size (375GB)
  --local-ssd-encryption-mode
  --local-ssd-recovery-timeout
  --discard-local-ssds-at-termination-timestamp

Instance:
  --zone
  --machine-type
  --custom-cpu
  --custom-memory
  --custom-extensions
  --custom-vm-type
  --image
  --image-family
  --image-project
  --image-family-scope
  --source-snapshot
  --source-machine-image
  --source-machine-image-csek-key-file
  --source-instance-template
  --accelerator
  --description
  --labels
  --tags
  --metadata
  --metadata-from-file
  --hostname
  --min-cpu-platform
  --threads-per-core
  --visible-core-count
  --turbo-mode
  --enable-display-device
  --enable-nested-virtualization
  --no-enable-nested-virtualization
  --enable-uefi-networking
  --no-enable-uefi-networking
  --erase-windows-vss-signature
  --expose-host-topology
  --no-expose-host-topology
  --can-ip-forward
  --deletion-protection
  --preemptible
  --provisioning-model
  --maintenance-policy
  --restart-on-failure
  --no-restart-on-failure
  --instance-termination-action
  --max-run-duration
  --termination-time
  --preemption-notice-duration
  --graceful-shutdown
  --graceful-shutdown-max-duration
  --skip-guest-os-shutdown
  --no-skip-guest-os-shutdown
  --host-error-timeout-seconds
  --availability-domain
  --min-node-cpu
  --performance-monitoring-unit
  --reservation
  --reservation-affinity
  --resource-policies
  --resource-manager-tags
  --node
  --node-affinity-file
  --node-group
  --node-project
  --async

Identity and shielding:
  --service-account
  --no-service-account
  --scopes
  --no-scopes
  --shielded-integrity-monitoring
  --shielded-secure-boot
  --shielded-vtpm
  --confidential-compute
  --confidential-compute-type
  --identity
  --identity-certificate
  --no-identity-certificate
  --identity-type
  --key-revocation-action-type
  --instance-kms-key
  --instance-kms-keyring
  --instance-kms-location
  --instance-kms-project
  --csek-key-file
  --require-csek-key-create
  --no-require-csek-key-create
  --svsm-config

Network:
  --address
  --no-address
  --network
  --subnet
  --network-tier
  --network-interface
  --network-performance-configs
  --private-network-ip
  --stack-type
  --public-ptr
  --no-public-ptr
  --public-ptr-domain
  --no-public-ptr-domain
  --external-ipv6-address
  --external-ipv6-prefix-length
  --internal-ipv6-address
  --internal-ipv6-prefix-length
  --ipv6-network-tier
  --ipv6-public-ptr-domain
  --private-ipv6-google-access-type
  --request-valid-for-duration

gcloud-wide flags (--project, --quiet, and the rest) are passed through.

Local paths on --metadata-from-file, --csek-key-file,
--source-machine-image-csek-key-file, and --node-affinity-file are rewritten
to /workspace when they exist under the monorepo root.

Examples:
  compute.sh web-1 --zone=europe-west1-b --machine-type=n2-standard-2 \
    --image-family=debian-13 --image-project=debian-cloud \
    --boot-disk-type=pd-ssd --boot-disk-size=50GB \
    --create-disk=name=web-1-data,type=pd-balanced,size=100GB,auto-delete=yes

  compute.sh batch-a batch-b --zone=us-central1-a --machine-type=e2-micro \
    --boot-disk-type=pd-standard --boot-disk-size=30GB
EOF
  common_flag_help
}

# Map an absolute host path into the compose mount (/workspace = REPO_ROOT).
# REPO_ROOT may be "/" (this checkout mounts the filesystem root).
workspace_path() {
  local abs="$1"
  local rel

  if [[ "$abs" == "$REPO_ROOT" ]]; then
    printf '%s\n' "/workspace"
    return 0
  fi

  case "$abs" in
    "$REPO_ROOT"/*)
      rel="${abs#"$REPO_ROOT"/}"
      printf '%s\n' "/workspace/${rel}"
      return 0
      ;;
  esac

  if [[ "$REPO_ROOT" == "/" && "$abs" == /* ]]; then
    printf '%s\n' "/workspace${abs}"
    return 0
  fi

  return 1
}

# Print the /workspace path when host_path exists under REPO_ROOT.
# Otherwise print host_path unchanged (container path, stdin "-", missing file).
map_if_under_repo() {
  local host_path="$1"
  local abs mapped

  case "$host_path" in
    -|/workspace|/workspace/*)
      printf '%s\n' "$host_path"
      return 0
      ;;
  esac

  if [[ -d "$host_path" ]]; then
    abs="$(cd "$host_path" && pwd)"
  elif [[ -e "$host_path" ]]; then
    abs="$(cd "$(dirname "$host_path")" && pwd)/$(basename "$host_path")"
  else
    printf '%s\n' "$host_path"
    return 0
  fi

  if mapped="$(workspace_path "$abs")"; then
    printf '%s\n' "$mapped"
  else
    printf '%s\n' "$host_path"
  fi
}

# KEY=path[,KEY=path...] with each existing repo path rewritten.
map_metadata_from_file() {
  local spec="$1"
  local pair key path mapped out=""
  local -a pairs

  IFS=',' read -ra pairs <<< "$spec"
  for pair in "${pairs[@]}"; do
    if [[ "$pair" == *=* ]]; then
      key="${pair%%=*}"
      path="${pair#*=}"
      mapped="${key}=$(map_if_under_repo "$path")"
    else
      mapped="$pair"
    fi
    if [[ -n "$out" ]]; then
      out+=",${mapped}"
    else
      out="$mapped"
    fi
  done
  printf '%s\n' "$out"
}

is_switch() {
  case "$1" in
    --async|--boot-disk-auto-delete|--no-boot-disk-auto-delete|--can-ip-forward|\
    --deletion-protection|--enable-display-device|\
    --enable-nested-virtualization|--no-enable-nested-virtualization|\
    --enable-uefi-networking|--no-enable-uefi-networking|\
    --erase-windows-vss-signature|\
    --expose-host-topology|--no-expose-host-topology|\
    --graceful-shutdown|--identity-certificate|--no-identity-certificate|\
    --preemptible|--require-csek-key-create|--no-require-csek-key-create|\
    --restart-on-failure|--no-restart-on-failure|\
    --shielded-integrity-monitoring|--no-shielded-integrity-monitoring|\
    --shielded-secure-boot|--no-shielded-secure-boot|\
    --shielded-vtpm|--no-shielded-vtpm|\
    --skip-guest-os-shutdown|--no-skip-guest-os-shutdown|\
    --confidential-compute|--custom-extensions|\
    --no-address|--public-ptr|--no-public-ptr|--no-public-ptr-domain|\
    --no-scopes|--no-service-account|\
    --quiet|--log-http|--user-output-enabled|--no-user-output-enabled|-q)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

file_flag_value() {
  local flag="$1"
  local value="$2"

  case "$flag" in
    --metadata-from-file)
      map_metadata_from_file "$value"
      ;;
    *)
      map_if_under_repo "$value"
      ;;
  esac
}

names=()
gcloud_args=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      usage
      exit 0
      ;;
    --metadata-from-file|--csek-key-file|--source-machine-image-csek-key-file|--node-affinity-file)
      if [[ $# -lt 2 ]]; then
        echo "error: $1 requires a value" >&2
        usage >&2
        exit 1
      fi
      gcloud_args+=("$1" "$(file_flag_value "$1" "$2")")
      shift 2
      ;;
    --metadata-from-file=*|--csek-key-file=*|--source-machine-image-csek-key-file=*|--node-affinity-file=*)
      flag="${1%%=*}"
      value="${1#*=}"
      if [[ -z "$value" ]]; then
        echo "error: $flag requires a value" >&2
        usage >&2
        exit 1
      fi
      gcloud_args+=("$flag" "$(file_flag_value "$flag" "$value")")
      shift
      ;;
    -*)
      if [[ "$1" == *=* ]] || is_switch "$1"; then
        gcloud_args+=("$1")
        shift
      elif [[ $# -ge 2 && "$2" != -* ]]; then
        gcloud_args+=("$1" "$2")
        shift 2
      else
        gcloud_args+=("$1")
        shift
      fi
      ;;
    *)
      names+=("$1")
      shift
      ;;
  esac
done

if [[ ${#names[@]} -eq 0 ]]; then
  echo "error: instance name required" >&2
  usage >&2
  exit 1
fi

run_gcp gcloud compute instances create "${names[@]}" "${gcloud_args[@]}"
