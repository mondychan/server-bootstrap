#!/usr/bin/env bash
# shellcheck disable=SC2034
# Module metadata variables are consumed dynamically by main.sh after sourcing this file.
set -euo pipefail

module_id="tailscale"
module_desc="Install Tailscale and register this server with a tailnet"
module_env="TAILSCALE_AUTH_KEY_FILE"
module_deps=()

install_tailscale() (
  local ID="" VERSION_CODENAME="" UBUNTU_CODENAME=""
  local codename repo_url tmp_file
  local source_list="/etc/apt/sources.list.d/tailscale.list"
  # shellcheck disable=SC1091
  source /etc/os-release || return 1
  codename="${UBUNTU_CODENAME:-$VERSION_CODENAME}"
  if [[ ("$ID" != debian && "$ID" != ubuntu) || ! "$codename" =~ ^[a-z][a-z0-9-]*$ ]]; then
    echo "ERROR: Tailscale package setup requires Debian or Ubuntu with a release codename" >&2
    return 1
  fi
  require_cmd apt-get curl || return 1

  repo_url="https://pkgs.tailscale.com/stable/${ID}"
  tmp_file="$(mktemp)" || return 1
  trap 'rm -f -- "$tmp_file"' EXIT
  curl -fsSL "${repo_url}/${codename}.noarmor.gpg" -o "$tmp_file" || return 1
  install -d -m 0755 /usr/share/keyrings || return 1
  install -m 0644 "$tmp_file" /usr/share/keyrings/tailscale-archive-keyring.gpg || return 1
  printf 'deb [signed-by=/usr/share/keyrings/tailscale-archive-keyring.gpg] %s %s main\n' "$repo_url" "$codename" >"$tmp_file" || return 1
  install -m 0644 "$tmp_file" "$source_list" || return 1
  # Keep cached indexes for other repositories available for dependencies.
  apt-get -qq --no-list-cleanup \
    -o "Dir::Etc::sourcelist=$source_list" \
    -o Dir::Etc::sourceparts=- \
    -o APT::Update::Error-Mode=any update || return 1
  DEBIAN_FRONTEND=noninteractive apt-get -y -qq install tailscale
)

tailscale_status_field() {
  # tailscale status --json prints top-level fields indented by two spaces.
  sed -n "s/^  \"$1\": \"\([^\"]*\)\",\{0,1\}$/\1/p"
}

module_plan() {
  echo "Plan: install Tailscale if needed and enable tailscaled"
  if [[ -n "${TAILSCALE_AUTH_KEY_FILE:-}" ]]; then
    echo "Plan: use the auth key file for new device registration"
  else
    echo "Plan: start registration and show a browser login link if needed"
  fi
}

module_apply() {
  local key_file="${TAILSCALE_AUTH_KEY_FILE:-}"
  local status state
  local -a up_args=(--timeout=20s)

  require_cmd systemctl sed || return 1
  if ! command -v tailscale >/dev/null 2>&1; then
    install_tailscale || return 1
  fi
  systemd_enable_verify tailscaled || return 1
  status="$(tailscale status --json --peers=false)" || return 1
  state="$(tailscale_status_field BackendState <<<"$status")"
  case "$state" in
  Running | NeedsMachineAuth) return 0 ;;
  NeedsLogin | NoState)
    if [[ -n "$key_file" ]]; then
      if [[ "$key_file" != /* || ! -f "$key_file" || ! -r "$key_file" || ! -s "$key_file" ]]; then
        echo "ERROR: TAILSCALE_AUTH_KEY_FILE must be an absolute path to a readable, non-empty key file" >&2
        return 1
      fi
      up_args+=("--auth-key=file:${key_file}")
    fi
    ;;
  esac

  if tailscale up "${up_args[@]}" >/dev/null 2>&1; then
    return 0
  fi

  # The CLI can time out while the service is waiting for an operator.
  status="$(tailscale status --json --peers=false)" || return 1
  state="$(tailscale_status_field BackendState <<<"$status")"
  if [[ "$state" == Running || "$state" == NeedsMachineAuth ]]; then
    return 0
  fi
  if [[ -z "$key_file" && "$state" == NeedsLogin && -n "$(tailscale_status_field AuthURL <<<"$status")" ]]; then
    return 0
  fi
  echo "ERROR: Tailscale registration failed. Check 'tailscale status' and 'journalctl -u tailscaled'." >&2
  return 1
}

module_verify() {
  local status state auth_url
  require_cmd systemctl tailscale sed || return 1
  if ! systemctl is-active --quiet tailscaled; then
    echo "ERROR: tailscaled is not active" >&2
    return 1
  fi
  status="$(tailscale status --json --peers=false)" || return 1
  state="$(tailscale_status_field BackendState <<<"$status")"
  case "$state" in
  Running)
    echo "OK: Tailscale is connected"
    return 0
    ;;
  NeedsMachineAuth)
    echo "WARN: Tailscale device approval is pending. Approve it at https://console.tailscale.com/admin/machines"
    return 0
    ;;
  NeedsLogin)
    auth_url="$(tailscale_status_field AuthURL <<<"$status")"
    if [[ -n "$auth_url" ]]; then
      echo "WARN: Tailscale login is pending. Open this link and sign in to the target tailnet:"
      printf '%s\n' "$auth_url"
      return 0
    fi
    ;;
  esac
  echo "ERROR: Tailscale is not connected and has no pending login or device approval (state=${state:-unknown})" >&2
  return 1
}
