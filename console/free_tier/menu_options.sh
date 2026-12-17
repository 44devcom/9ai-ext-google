#!/usr/bin/env bash
# Option catalog for menu.sh. Sourced, not run.
set -euo pipefail

catalog_usage() {
  cat <<'EOF'
Usage:
  menu_options.sh

Option catalog for menu.sh. Sourced, not run. --help does not open dialog.
EOF
}

declare -A q_type q_flag q_neg q_choices q_required q_val q_ids

q_add() {
  local script="$1" id="$2" type="$3" flag="$4"
  local required="${5:-0}" default="${6:-}" choices="${7:-}" neg="${8:-}"

  q_type["$script|$id"]="$type"
  q_flag["$script|$id"]="$flag"
  q_required["$script|$id"]="$required"
  q_choices["$script|$id"]="$choices"
  q_neg["$script|$id"]="$neg"
  if [[ -n "${q_ids[$script]:-}" ]]; then
    q_ids["$script"]+=$'\n'"$id"
  else
    q_ids["$script"]="$id"
  fi
  if [[ -n "$default" ]]; then
    q_val["$script|$id"]="$default"
  fi
}

q_tag() {
  local script="$1" id="$2"
  local type="${q_type[$script|$id]}"
  local choices="${q_choices[$script|$id]:-}"
  case "$type" in
    enum) printf '%s(%s)' "$id" "$choices" ;;
    bool) printf '%s(on|off)' "$id" ;;
    *) printf '%s' "$id" ;;
  esac
}

q_check() {
  local script="$1" id="$2" value="$3"
  local type="${q_type[$script|$id]}"
  local choices="${q_choices[$script|$id]:-}"
  local c ok
  local -a opts=()

  [[ -z "$value" ]] && return 0
  case "$type" in
    integer)
      if [[ ! "$value" =~ ^[0-9]+$ ]]; then
        printf 'integer required\n'
        return 1
      fi
      ;;
    bool)
      case "$value" in
        on|off) ;;
        *)
          printf 'use on, off, or empty\n'
          return 1
          ;;
      esac
      ;;
    enum)
      IFS='|' read -r -a opts <<<"$choices"
      ok=1
      for c in "${opts[@]}"; do
        if [[ "$c" == "$value" ]]; then
          ok=0
          break
        fi
      done
      if [[ "$ok" -ne 0 ]]; then
        printf 'choices: %s\n' "${choices//|/, }"
        return 1
      fi
      ;;
  esac
}

q_list_items() {
  local script="$1" id="$2"
  local -n _list="$3"
  local val="${q_val[$script|$id]:-}"
  local line
  _list=()
  [[ -z "$val" ]] && return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -z "$line" ]] && continue
    _list+=("$line")
  done <<<"$val"
}

q_list_store() {
  local script="$1" id="$2"
  shift 2
  local joined="" line
  for line in "$@"; do
    if [[ -z "$joined" ]]; then
      joined="$line"
    else
      joined+=$'\n'"$line"
    fi
  done
  q_val["$script|$id"]="$joined"
}

q_apply() {
  local script="$1" tag="$2" value="$3"
  local id index
  local -a cur=() next=()
  local i=1 item

  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  [[ "$value" == "-" ]] && value=""

  if [[ "$tag" == *#add ]]; then
    id="${tag%#add}"
    [[ -z "$value" || "$value" == "(add)" ]] && return 0
    q_list_items "$script" "$id" cur
    cur+=("$value")
    q_list_store "$script" "$id" "${cur[@]}"
    return 0
  fi

  if [[ "$tag" == *#* ]]; then
    id="${tag%%#*}"
    index="${tag#*#}"
    q_list_items "$script" "$id" cur
    for item in "${cur[@]}"; do
      if [[ "$i" == "$index" ]]; then
        [[ -n "$value" ]] && next+=("$value")
      else
        next+=("$item")
      fi
      i=$((i + 1))
    done
    if [[ ${#next[@]} -eq 0 ]]; then
      q_val["$script|$id"]=""
    else
      q_list_store "$script" "$id" "${next[@]}"
    fi
    return 0
  fi

  if [[ "$tag" == *'('* ]]; then
    id="${tag%%\(*}"
  else
    id="$tag"
  fi
  if [[ -z "${q_type[$script|$id]:-}" ]]; then
    printf 'unknown question: %s\n' "$tag"
    return 1
  fi
  if ! q_check "$script" "$id" "$value"; then
    return 1
  fi
  q_val["$script|$id"]="$value"
}

q_menu_items() {
  local script="$1"
  local -n _rows="$2"
  local id type tag val line i
  local -a cur=()
  _rows=()
  while IFS= read -r id || [[ -n "$id" ]]; do
    [[ -z "$id" ]] && continue
    type="${q_type[$script|$id]}"
    if [[ "$type" == list ]]; then
      cur=()
      q_list_items "$script" "$id" cur
      i=1
      for line in "${cur[@]}"; do
        _rows+=("${id}#${i}" "$line")
        i=$((i + 1))
      done
      _rows+=("${id}#add" "(add)")
    else
      tag="$(q_tag "$script" "$id")"
      val="${q_val[$script|$id]:-}"
      [[ -z "$val" ]] && val="-"
      _rows+=("$tag" "$val")
    fi
  done <<<"${q_ids[$script]}"
}

q_missing() {
  local script="$1"
  local id val
  while IFS= read -r id || [[ -n "$id" ]]; do
    [[ -z "$id" ]] && continue
    [[ "${q_required[$script|$id]:-0}" == 1 ]] || continue
    val="${q_val[$script|$id]:-}"
    if [[ -z "$val" ]]; then
      printf '%s is required\n' "$id"
    fi
  done <<<"${q_ids[$script]}"
  if [[ "$script" == cloudrun.sh ]]; then
    if [[ -z "${q_val[cloudrun.sh|image]:-}" && -z "${q_val[cloudrun.sh|source]:-}" ]]; then
      printf '%s\n' "image or source is required"
    fi
  fi
  if [[ "$script" == appengine.sh && "${q_val[appengine.sh|command]:-}" == create ]]; then
    if [[ -z "${q_val[appengine.sh|region]:-}" ]]; then
      printf '%s\n' "region is required"
    fi
  fi
}

q_build() {
  local script="$1"
  local -n _argv="$2"
  local id type flag neg val line
  local -a lines=()
  _argv=()

  if [[ "$script" == appengine.sh ]]; then
    local cmd region yaml
    cmd="${q_val[appengine.sh|command]:-}"
    region="${q_val[appengine.sh|region]:-}"
    yaml="${q_val[appengine.sh|app-yaml]:-}"
    if [[ "$cmd" == create ]]; then
      _argv=(create "--region=${region}")
    elif [[ "$cmd" == deploy ]]; then
      _argv=(deploy "$yaml")
    fi
    return 0
  fi

  while IFS= read -r id || [[ -n "$id" ]]; do
    [[ -z "$id" ]] && continue
    type="${q_type[$script|$id]}"
    flag="${q_flag[$script|$id]}"
    neg="${q_neg[$script|$id]:-}"
    val="${q_val[$script|$id]:-}"
    case "$type" in
      list)
        lines=()
        if [[ -n "$val" ]]; then
          while IFS= read -r line || [[ -n "$line" ]]; do
            [[ -z "$line" ]] && continue
            lines+=("$line")
          done <<<"$val"
        fi
        if [[ ${#lines[@]} -eq 0 ]]; then
          continue
        fi
        if [[ -z "$flag" ]]; then
          _argv+=("${lines[@]}")
        else
          for line in "${lines[@]}"; do
            _argv+=("${flag}=${line}")
          done
        fi
        ;;
      bool)
        case "$val" in
          on) _argv+=("$flag") ;;
          off) [[ -n "$neg" ]] && _argv+=("$neg") ;;
        esac
        ;;
      *)
        [[ -z "$val" ]] && continue
        if [[ "$script" == cloudbuild.sh && "$id" == source ]]; then
          [[ "${q_val[cloudbuild.sh|no-source]:-}" == on ]] && continue
        fi
        if [[ -z "$flag" ]]; then
          _argv+=("$val")
        else
          _argv+=("${flag}=${val}")
        fi
        ;;
    esac
  done <<<"${q_ids[$script]}"
}

# Box size in character cells that stays inside a rows-by-cols window.
# Prints: height width list-height
fit_box() {
  local rows="$1" cols="$2"
  local box_h box_w list_h

  box_h=$((rows - 4))
  box_w=$((cols - 4))
  if ((box_h < 1)); then box_h=$rows; fi
  if ((box_w < 1)); then box_w=$cols; fi
  if ((box_h > rows)); then box_h=$rows; fi
  if ((box_w > cols)); then box_w=$cols; fi
  if ((box_h < 1)); then box_h=1; fi
  if ((box_w < 1)); then box_w=1; fi

  # Title, prompt, and buttons sit outside the scrolling list.
  list_h=$((box_h - 8))
  if ((list_h < 3)); then list_h=3; fi
  if ((list_h >= box_h)); then list_h=$((box_h - 1)); fi
  if ((list_h < 1)); then list_h=1; fi
  if ((list_h > box_h)); then list_h=$box_h; fi
  printf '%s %s %s\n' "$box_h" "$box_w" "$list_h"
}

q_trim_default() {
  local value="$1"
  if [[ "$value" == \"*\" || "$value" == \'*\' ]]; then
    value="${value:1:$((${#value} - 2))}"
  fi
  value="${value%,}"
  # A lone dot is the Cloud Build source default, not sentence punctuation.
  if [[ "$value" != "." ]]; then
    value="${value%.}"
  fi
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  printf '%s' "$value"
}

q_set_default_if_empty() {
  local script="$1" id="$2" value="$3"
  [[ -z "$value" ]] && return 0
  [[ -n "${q_val[$script|$id]:-}" ]] && return 0
  [[ -z "${q_type[$script|$id]:-}" ]] && return 0
  if ! q_check "$script" "$id" "$value" >/dev/null; then
    return 0
  fi
  q_val["$script|$id"]="$value"
}

# Fill empty answers from defaults stated in a script's --help text.
q_apply_help_defaults() {
  local script="$1" help="$2"
  local line flag value id token

  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" =~ --([A-Za-z0-9-]+).*default:[[:space:]]*([^[:space:]]+) ]]; then
      flag="${BASH_REMATCH[1]}"
      value="$(q_trim_default "${BASH_REMATCH[2]}")"
      value="${value%)}"
      q_set_default_if_empty "$script" "$flag" "$value"
    fi
    if [[ "$line" =~ --([A-Za-z0-9-]+)[[:space:]]+defaults[[:space:]]+to[[:space:]]+([^[:space:],]+) ]]; then
      flag="${BASH_REMATCH[1]}"
      value="$(q_trim_default "${BASH_REMATCH[2]}")"
      q_set_default_if_empty "$script" "$flag" "$value"
    fi
    if [[ "$line" =~ ([A-Z][A-Z0-9_]+)[[:space:]]+defaults[[:space:]]+to[[:space:]]+([^[:space:]]+) ]]; then
      token="${BASH_REMATCH[1]}"
      value="$(q_trim_default "${BASH_REMATCH[2]}")"
      case "$token" in
        SOURCE) id=source ;;
        APP_YAML) id=app-yaml ;;
        *) id="" ;;
      esac
      if [[ -n "$id" ]]; then
        q_set_default_if_empty "$script" "$id" "$value"
      fi
    fi
  done <<<"$help"
}

q_init() {
  q_add initialize.sh region string --region
  q_add initialize.sh skip-apis bool --skip-apis
  q_add initialize.sh skip-iam bool --skip-iam
  q_add initialize.sh skip-bucket bool --skip-bucket

  q_add compute.sh names list "" 1
  q_add compute.sh boot-disk-type enum --boot-disk-type 0 "" \
    "pd-standard|pd-balanced|pd-ssd|pd-extreme|hyperdisk-balanced|hyperdisk-extreme|hyperdisk-throughput|hyperdisk-ml"
  q_add compute.sh boot-disk-size string --boot-disk-size
  q_add compute.sh boot-disk-interface enum --boot-disk-interface 0 "" "SCSI|NVME"
  q_add compute.sh boot-disk-device-name string --boot-disk-device-name
  q_add compute.sh boot-disk-auto-delete bool --boot-disk-auto-delete 0 "" "" --no-boot-disk-auto-delete
  q_add compute.sh boot-disk-provisioned-iops integer --boot-disk-provisioned-iops
  q_add compute.sh boot-disk-provisioned-throughput integer --boot-disk-provisioned-throughput
  q_add compute.sh boot-disk-kms-key string --boot-disk-kms-key
  q_add compute.sh boot-disk-kms-keyring string --boot-disk-kms-keyring
  q_add compute.sh boot-disk-kms-location string --boot-disk-kms-location
  q_add compute.sh boot-disk-kms-project string --boot-disk-kms-project
  q_add compute.sh create-disk list --create-disk
  q_add compute.sh disk list --disk
  q_add compute.sh local-ssd list --local-ssd
  q_add compute.sh local-ssd-encryption-mode string --local-ssd-encryption-mode
  q_add compute.sh local-ssd-recovery-timeout string --local-ssd-recovery-timeout
  q_add compute.sh discard-local-ssds-at-termination-timestamp string --discard-local-ssds-at-termination-timestamp
  q_add compute.sh zone string --zone
  q_add compute.sh machine-type string --machine-type
  q_add compute.sh custom-cpu integer --custom-cpu
  q_add compute.sh custom-memory integer --custom-memory
  q_add compute.sh custom-extensions bool --custom-extensions
  q_add compute.sh custom-vm-type string --custom-vm-type
  q_add compute.sh image string --image
  q_add compute.sh image-family string --image-family
  q_add compute.sh image-project string --image-project
  q_add compute.sh image-family-scope string --image-family-scope
  q_add compute.sh source-snapshot string --source-snapshot
  q_add compute.sh source-machine-image string --source-machine-image
  q_add compute.sh source-machine-image-csek-key-file file --source-machine-image-csek-key-file
  q_add compute.sh source-instance-template string --source-instance-template
  q_add compute.sh accelerator list --accelerator
  q_add compute.sh description string --description
  q_add compute.sh labels string --labels
  q_add compute.sh tags list --tags
  q_add compute.sh metadata list --metadata
  q_add compute.sh metadata-from-file file --metadata-from-file
  q_add compute.sh hostname string --hostname
  q_add compute.sh min-cpu-platform string --min-cpu-platform
  q_add compute.sh threads-per-core integer --threads-per-core
  q_add compute.sh visible-core-count integer --visible-core-count
  q_add compute.sh turbo-mode string --turbo-mode
  q_add compute.sh enable-display-device bool --enable-display-device
  q_add compute.sh enable-nested-virtualization bool --enable-nested-virtualization 0 "" "" --no-enable-nested-virtualization
  q_add compute.sh enable-uefi-networking bool --enable-uefi-networking 0 "" "" --no-enable-uefi-networking
  q_add compute.sh erase-windows-vss-signature bool --erase-windows-vss-signature
  q_add compute.sh expose-host-topology bool --expose-host-topology 0 "" "" --no-expose-host-topology
  q_add compute.sh can-ip-forward bool --can-ip-forward
  q_add compute.sh deletion-protection bool --deletion-protection
  q_add compute.sh preemptible bool --preemptible
  q_add compute.sh provisioning-model string --provisioning-model
  q_add compute.sh maintenance-policy string --maintenance-policy
  q_add compute.sh restart-on-failure bool --restart-on-failure 0 "" "" --no-restart-on-failure
  q_add compute.sh instance-termination-action string --instance-termination-action
  q_add compute.sh max-run-duration string --max-run-duration
  q_add compute.sh termination-time string --termination-time
  q_add compute.sh preemption-notice-duration string --preemption-notice-duration
  q_add compute.sh graceful-shutdown bool --graceful-shutdown
  q_add compute.sh graceful-shutdown-max-duration string --graceful-shutdown-max-duration
  q_add compute.sh skip-guest-os-shutdown bool --skip-guest-os-shutdown 0 "" "" --no-skip-guest-os-shutdown
  q_add compute.sh host-error-timeout-seconds integer --host-error-timeout-seconds
  q_add compute.sh availability-domain string --availability-domain
  q_add compute.sh min-node-cpu integer --min-node-cpu
  q_add compute.sh performance-monitoring-unit string --performance-monitoring-unit
  q_add compute.sh reservation string --reservation
  q_add compute.sh reservation-affinity string --reservation-affinity
  q_add compute.sh resource-policies string --resource-policies
  q_add compute.sh resource-manager-tags string --resource-manager-tags
  q_add compute.sh node string --node
  q_add compute.sh node-affinity-file file --node-affinity-file
  q_add compute.sh node-group string --node-group
  q_add compute.sh node-project string --node-project
  q_add compute.sh async bool --async
  q_add compute.sh service-account string --service-account
  q_add compute.sh no-service-account bool --no-service-account
  q_add compute.sh scopes string --scopes
  q_add compute.sh no-scopes bool --no-scopes
  q_add compute.sh shielded-integrity-monitoring bool --shielded-integrity-monitoring 0 "" "" --no-shielded-integrity-monitoring
  q_add compute.sh shielded-secure-boot bool --shielded-secure-boot 0 "" "" --no-shielded-secure-boot
  q_add compute.sh shielded-vtpm bool --shielded-vtpm 0 "" "" --no-shielded-vtpm
  q_add compute.sh confidential-compute bool --confidential-compute
  q_add compute.sh confidential-compute-type string --confidential-compute-type
  q_add compute.sh identity string --identity
  q_add compute.sh identity-certificate bool --identity-certificate 0 "" "" --no-identity-certificate
  q_add compute.sh identity-type string --identity-type
  q_add compute.sh key-revocation-action-type string --key-revocation-action-type
  q_add compute.sh instance-kms-key string --instance-kms-key
  q_add compute.sh instance-kms-keyring string --instance-kms-keyring
  q_add compute.sh instance-kms-location string --instance-kms-location
  q_add compute.sh instance-kms-project string --instance-kms-project
  q_add compute.sh csek-key-file file --csek-key-file
  q_add compute.sh require-csek-key-create bool --require-csek-key-create 0 "" "" --no-require-csek-key-create
  q_add compute.sh svsm-config string --svsm-config
  q_add compute.sh address string --address
  q_add compute.sh no-address bool --no-address
  q_add compute.sh network string --network
  q_add compute.sh subnet string --subnet
  q_add compute.sh network-tier string --network-tier
  q_add compute.sh network-interface list --network-interface
  q_add compute.sh network-performance-configs string --network-performance-configs
  q_add compute.sh private-network-ip string --private-network-ip
  q_add compute.sh stack-type string --stack-type
  q_add compute.sh public-ptr bool --public-ptr 0 "" "" --no-public-ptr
  q_add compute.sh public-ptr-domain string --public-ptr-domain
  q_add compute.sh no-public-ptr-domain bool --no-public-ptr-domain
  q_add compute.sh external-ipv6-address string --external-ipv6-address
  q_add compute.sh external-ipv6-prefix-length integer --external-ipv6-prefix-length
  q_add compute.sh internal-ipv6-address string --internal-ipv6-address
  q_add compute.sh internal-ipv6-prefix-length integer --internal-ipv6-prefix-length
  q_add compute.sh ipv6-network-tier string --ipv6-network-tier
  q_add compute.sh ipv6-public-ptr-domain string --ipv6-public-ptr-domain
  q_add compute.sh private-ipv6-google-access-type string --private-ipv6-google-access-type
  q_add compute.sh request-valid-for-duration string --request-valid-for-duration
  q_add compute.sh project string --project
  q_add compute.sh quiet bool --quiet

  q_add storage.sh bucket string "" 1
  q_add storage.sh location enum --location 0 "" "us-central1|us-east1|us-west1"
  q_add storage.sh project string --project
  q_add storage.sh uniform-bucket-level-access bool --uniform-bucket-level-access
  q_add storage.sh public-access-prevention string --public-access-prevention
  q_add storage.sh labels string --labels

  q_add secrets.sh secret string "" 1
  q_add secrets.sh data-file file --data-file
  q_add secrets.sh replication-policy enum --replication-policy 0 "" "automatic|user-managed"
  q_add secrets.sh locations string --locations

  q_add pubsub.sh topic string "" 1
  q_add pubsub.sh subscription string --subscription

  q_add cloudrun.sh service string "" 1
  q_add cloudrun.sh image string --image
  q_add cloudrun.sh source directory --source
  q_add cloudrun.sh region string --region

  q_add functions.sh name string "" 1
  q_add functions.sh runtime string --runtime
  q_add functions.sh trigger-http bool --trigger-http
  q_add functions.sh trigger-topic string --trigger-topic
  q_add functions.sh source directory --source
  q_add functions.sh region string --region

  q_add appengine.sh command enum "" 1 "" "create|deploy"
  q_add appengine.sh region string --region
  q_add appengine.sh app-yaml file ""

  q_add cloudbuild.sh source directory ""
  q_add cloudbuild.sh no-source bool --no-source
  q_add cloudbuild.sh config file --config
  q_add cloudbuild.sh tag string --tag
  q_add cloudbuild.sh pack string --pack
  q_add cloudbuild.sh machine-type enum --machine-type 0 "" \
    "e2-medium|e2-standard-2|e2-highcpu-8|e2-highcpu-32|n1-highcpu-8|n1-highcpu-32"
  q_add cloudbuild.sh disk-size integer --disk-size
  q_add cloudbuild.sh timeout string --timeout
  q_add cloudbuild.sh region string --region
  q_add cloudbuild.sh substitutions string --substitutions
  q_add cloudbuild.sh async bool --async
  q_add cloudbuild.sh no-cache bool --no-cache
  q_add cloudbuild.sh suppress-logs bool --suppress-logs
  q_add cloudbuild.sh service-account string --service-account
  q_add cloudbuild.sh worker-pool string --worker-pool
  q_add cloudbuild.sh worker-release string --worker-release
  q_add cloudbuild.sh dir string --dir
  q_add cloudbuild.sh gcs-log-dir string --gcs-log-dir
  q_add cloudbuild.sh gcs-source-staging-dir string --gcs-source-staging-dir
  q_add cloudbuild.sh git-source-dir string --git-source-dir
  q_add cloudbuild.sh git-source-revision string --git-source-revision
  q_add cloudbuild.sh revision string --revision
  q_add cloudbuild.sh ignore-file file --ignore-file
  q_add cloudbuild.sh default-buckets-behavior enum --default-buckets-behavior 0 "" \
    "legacy-bucket|regional-user-owned-bucket"
  q_add cloudbuild.sh polling-interval integer --polling-interval
  q_add cloudbuild.sh project string --project
  q_add cloudbuild.sh quiet bool --quiet
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  catalog_usage
  exit 0
fi

if [[ -z "${q_ready:-}" ]]; then
  q_init
  q_ready=1
fi
