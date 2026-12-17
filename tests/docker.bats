#!/usr/bin/env bats

setup() {
  cd "$BATS_TEST_TMPDIR"
  mkdir -p etc/apt/sources.list.d
  sed 's#/etc/#./etc/#g; s#/usr/share/#./usr/share/#g' \
    "$BATS_TEST_DIRNAME/../modules/30-docker.sh" > docker.sh
  source ./docker.sh
  DOCKER_HELLO=0
}

validate_bool_01() { :; }
require_cmd() { :; }
dpkg() { :; }
apt_update_once() { :; }
apt_mark_stale() { :; }
apt-get() { :; }
systemd_enable_verify() { :; }
curl() { echo "$2" > "$4"; }
safe_write_file() { cat > "$1"; }

@test "Docker uses Debian's key and suite and removes legacy entries" {
  printf 'ID=debian\nVERSION_CODENAME=bookworm\n' > etc/os-release
  printf '%s\n' keep https://download.docker.com/linux/{debian,ubuntu} > etc/apt/sources.list
  echo https://download.docker.com/linux/debian > etc/apt/sources.list.d/old.list
  module_apply
  [[ $(cat etc/apt/sources.list) == keep ]]
  [[ ! -e etc/apt/sources.list.d/old.list ]]
  grep -Fx 'https://download.docker.com/linux/debian/gpg' etc/apt/keyrings/docker.asc
  grep -Fx 'URIs: https://download.docker.com/linux/debian' etc/apt/sources.list.d/docker.sources
  grep -Fx 'Suites: bookworm' etc/apt/sources.list.d/docker.sources
}

@test "Docker prefers UBUNTU_CODENAME on Ubuntu" {
  printf 'ID=ubuntu\nUBUNTU_CODENAME=noble\nVERSION_CODENAME=other\n' > etc/os-release
  module_apply
  grep -Fx 'https://download.docker.com/linux/ubuntu/gpg' etc/apt/keyrings/docker.asc
  grep -Fx 'URIs: https://download.docker.com/linux/ubuntu' etc/apt/sources.list.d/docker.sources
  grep -Fx 'Suites: noble' etc/apt/sources.list.d/docker.sources
}
