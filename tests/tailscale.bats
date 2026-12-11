#!/usr/bin/env bats

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  unset TAILSCALE_AUTH_KEY_FILE
  mock_state=NeedsLogin
  mock_auth_url=""
  mock_up_log="$BATS_TEST_TMPDIR/up-args"
  mock_key_file="$BATS_TEST_TMPDIR/auth-key"
}

systemctl() { :; }

tailscale() {
  case "$1" in
    status)
      printf '{\n  "BackendState": "%s",\n  "AuthURL": "%s"\n}\n' "$mock_state" "$mock_auth_url"
      ;;
    up)
      printf '%s\n' "$@" >"$mock_up_log"
      if [[ "${2:-}" == --timeout=20s && "$#" -eq 2 ]]; then
        mock_auth_url=https://login.tailscale.com/a/test
      elif [[ "${3:-}" == "--auth-key=file:${mock_key_file}" && "$mock_key_valid" == 1 ]]; then
        mock_state=NeedsMachineAuth
      fi
      # The CLI exits with a timeout while operator action is pending.
      return 1
      ;;
    *) return 2 ;;
  esac
}

apply_tailscale() {
  source ./lib/common.sh
  source ./modules/70-tailscale.sh
  module_apply && module_verify
}

@test "tailscale prints a browser login link and exits while login is pending" {
  run apply_tailscale
  [ "$status" -eq 0 ]
  [[ "$output" == *"https://login.tailscale.com/a/test"* ]]
  [[ "$output" == *"login is pending"* ]]
}

@test "tailscale passes only the auth key file path and reports pending device approval" {
  mock_key_valid=1
  printf '%s\n' 'test-secret-value' >"$mock_key_file"
  TAILSCALE_AUTH_KEY_FILE="$mock_key_file"
  run apply_tailscale
  [ "$status" -eq 0 ]
  [[ "$output" == *"device approval is pending"* ]]
  [[ "$output" != *"test-secret-value"* ]]
  grep -Fxq -- "--auth-key=file:${mock_key_file}" "$mock_up_log"
}

@test "tailscale reuses a running connection without reading a one-time key again" {
  mock_state=Running
  TAILSCALE_AUTH_KEY_FILE="$mock_key_file"
  run apply_tailscale
  [ "$status" -eq 0 ]
  [[ "$output" == *"Tailscale is connected"* ]]
  [ ! -e "$mock_up_log" ]
}

@test "tailscale fails when a key does not register the device" {
  mock_key_valid=0
  printf '%s\n' 'invalid-test-key' >"$mock_key_file"
  TAILSCALE_AUTH_KEY_FILE="$mock_key_file"
  run apply_tailscale
  [ "$status" -ne 0 ]
  [[ "$output" == *"registration failed"* ]]
  [[ "$output" != *"invalid-test-key"* ]]
}

install_tailscale_on_jammy() {
  builtin source ./lib/common.sh
  builtin source ./modules/70-tailscale.sh

  source() { ID=ubuntu VERSION_CODENAME=jammy; }
  curl() { :; }
  install() { :; }
  apt-get() {
    case "${*: -1}" in
      update)
        if [[ " $* " != *" Dir::Etc::sourcelist=/etc/apt/sources.list.d/tailscale.list "* ||
              " $* " != *" Dir::Etc::sourceparts=- "* ||
              " $* " != *" --no-list-cleanup "* ]]; then
          echo "E: The Firezone repository has no Release file."
          return 100
        fi
        ;;
      tailscale)
        [[ "$*" == "-y -qq install tailscale" ]] || return 2
        echo "Tailscale package installed"
        ;;
      *) return 2 ;;
    esac
  }

  install_tailscale
}

@test "tailscale refreshes only its repository and preserves other package indexes" {
  run install_tailscale_on_jammy
  [ "$status" -eq 0 ]
  [[ "$output" == *"Tailscale package installed"* ]]
}
