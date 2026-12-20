#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${ENV_FILE:-$ROOT_DIR/.env.iot}"
APP_DIR="$ROOT_DIR/android-hybird-mutisys-iot"

load_env() {
  if [[ -f "$ENV_FILE" ]]; then
    set -a
    # shellcheck disable=SC1090
    source "$ENV_FILE"
    set +a
  fi

  APP_NAME="${APP_NAME:-android-hybird-mutisys-iot}"
  IOT_PORT="${IOT_PORT:-22}"
  IOT_REMOTE_PATH="${IOT_REMOTE_PATH:-/opt/$APP_NAME}"
  IOT_CONTAINER_NAME="${IOT_CONTAINER_NAME:-$APP_NAME}"
  IOT_IMAGE_NAME="${IOT_IMAGE_NAME:-$APP_NAME:latest}"
  IOT_HTTP_PORT="${IOT_HTTP_PORT:-8080}"
}

log()  { printf '\n==> %s\n' "$*"; }
warn() { printf '\nWARNING: %s\n' "$*" >&2; }
die()  { printf '\nERROR: %s\n' "$*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"; }

command_for() {
  if command -v ionic >/dev/null 2>&1; then
    printf '%s' ionic
  elif [[ -x "$APP_DIR/node_modules/.bin/ionic" ]]; then
    printf '%s' "$APP_DIR/node_modules/.bin/ionic"
  else
    printf ''
  fi
}

prompt_remote() {
  if [[ -z "${IOT_USER:-}" || -z "${IOT_HOST:-}" ]]; then
    read -r -p "IoT SSH user: " IOT_USER
    read -r -p "IoT host/IP: " IOT_HOST
  fi

  [[ -n "$IOT_USER" && -n "$IOT_HOST" ]] || die "IOT_USER and IOT_HOST are required"
  SSH_TARGET="$IOT_USER@$IOT_HOST"
  SSH_ARGS=(-p "$IOT_PORT")
  SCP_ARGS=(-P "$IOT_PORT")
  if [[ -n "${IOT_SSH_KEY:-}" ]]; then
    SSH_ARGS+=(-i "$IOT_SSH_KEY")
    SCP_ARGS+=(-i "$IOT_SSH_KEY")
  fi
}

check_prerequisites() {
  log "Checking development prerequisites"
  need node
  need npm
  need java
  need adb
  need curl
  node --version
  npm --version
  java -version 2>&1 | head -n 1
  adb version | head -n 1

  if [[ -n "${ANDROID_SDK_ROOT:-}" && -d "$ANDROID_SDK_ROOT" ]]; then
    echo "ANDROID_SDK_ROOT=$ANDROID_SDK_ROOT"
  else
    warn "ANDROID_SDK_ROOT is not set or does not point to a directory"
  fi

  if [[ -n "${JAVA_HOME:-}" && -d "$JAVA_HOME" ]]; then
    echo "JAVA_HOME=$JAVA_HOME"
  else
    warn "JAVA_HOME is not set or does not point to a directory"
  fi
}

setup_project() {
  log "Creating Ionic/Capacitor project structure"
  mkdir -p "$ROOT_DIR/android" "$ROOT_DIR/iot" "$ROOT_DIR/scripts"

  if [[ ! -d "$APP_DIR" ]]; then
    need npx
    npx --yes @ionic/cli start "$APP_DIR" blank --type=angular --capacitor --no-interactive
  else
    echo "App already exists: $APP_DIR"
  fi

  cd "$APP_DIR"
  npm install
  npx ionic capacitor add android

  if [[ ! -f "$ROOT_DIR/.env.iot" ]]; then
    cp "$ROOT_DIR/.env.iot.example" "$ROOT_DIR/.env.iot"
    echo "Created $ROOT_DIR/.env.iot"
  fi

  mkdir -p "$ROOT_DIR/iot"
}

install_dependencies() {
  log "Installing JavaScript dependencies"
  cd "$APP_DIR"
  npm install
}

build_android() {
  log "Building Android application"
  [[ -d "$APP_DIR" ]] || die "App not found. Run: $0 setup"
  cd "$APP_DIR"
  npm run build
  npx ionic capacitor sync android
  cd android
  ./gradlew assembleDebug
}

run_tests() {
  log "Running project tests"
  [[ -d "$APP_DIR" ]] || die "App not found. Run: $0 setup"
  cd "$APP_DIR"
  npm test -- --watch=false
}

start_local() {
  log "Starting local Ionic and IoT services"
  if [[ -d "$APP_DIR" ]]; then
    cd "$APP_DIR"
    npm run start -- --host 0.0.0.0 &
  fi

  cd "$ROOT_DIR/iot"
  node server.js &
  wait
}

deploy_scp() {
  prompt_remote
  need ssh
  need scp
  need rsync

  log "Deploying IoT files over SSH"
  ssh "${SSH_ARGS[@]}" "$SSH_TARGET" "mkdir -p '$IOT_REMOTE_PATH' '$IOT_REMOTE_PATH/backups'"

  if ssh "${SSH_ARGS[@]}" "$SSH_TARGET" "test -d '$IOT_REMOTE_PATH/current'"; then
    ssh "${SSH_ARGS[@]}" "$SSH_TARGET" \
      "rm -rf '$IOT_REMOTE_PATH/previous'; mv '$IOT_REMOTE_PATH/current' '$IOT_REMOTE_PATH/previous'"
  fi

  ssh "${SSH_ARGS[@]}" "$SSH_TARGET" "mkdir -p '$IOT_REMOTE_PATH/current'"
  rsync -az --delete -e "ssh ${SSH_ARGS[*]}" \
    "$ROOT_DIR/iot/" "$SSH_TARGET:$IOT_REMOTE_PATH/current/"
  ssh "${SSH_ARGS[@]}" "$SSH_TARGET" \
    "cd '$IOT_REMOTE_PATH/current' && npm install --omit=dev && (pm2 restart '$APP_NAME' || pm2 start server.js --name '$APP_NAME')"
}

deploy_docker() {
  prompt_remote
  need ssh
  need scp
  need docker

  log "Building and deploying Docker image"
  docker build -t "$IOT_IMAGE_NAME" "$ROOT_DIR/iot"

  local archive
  archive="$(mktemp --suffix=.tar)"
  docker save "$IOT_IMAGE_NAME" -o "$archive"
  scp "${SCP_ARGS[@]}" "$archive" "$SSH_TARGET:/tmp/$APP_NAME.tar"
  rm -f "$archive"

  ssh "${SSH_ARGS[@]}" "$SSH_TARGET" \
    "docker load -i '/tmp/$APP_NAME.tar' &&
     docker rm -f '$IOT_CONTAINER_NAME' >/dev/null 2>&1 || true
     docker run -d --restart unless-stopped --name '$IOT_CONTAINER_NAME' -p '$IOT_HTTP_PORT:8080' '$IOT_IMAGE_NAME'"
}

update_remote() {
  log "Pulling latest source and redeploying"
  cd "$ROOT_DIR"
  git pull --ff-only
  deploy_docker
}

usage() {
  cat <<EOF
Usage: $(basename "$0") <command>

Commands:
  check          Check local Node, Java, Android, and environment tools
  setup          Create the Ionic/Android and IoT project structure
  install        Install local JavaScript dependencies
  build          Build and sync the Android debug APK
  test           Run Ionic application tests once
  start          Start local Ionic and IoT services
  deploy-scp     Auto-backup and rsync-deploy IoT files over SSH
  deploy-docker  Build, transfer, and run the IoT Docker container
  update         Git pull and redeploy with Docker
  help           Show this help

Copy .env.iot.example to .env.iot, then set IOT_USER and IOT_HOST.
EOF
}

load_env

case "${1:-help}" in
  check) check_prerequisites ;;
  setup) setup_project ;;
  install) install_dependencies ;;
  build) build_android ;;
  test) run_tests ;;
  start) start_local ;;
  deploy-scp) deploy_scp ;;
  deploy-docker) deploy_docker ;;
  update) update_remote ;;
  help|--help|-h) usage ;;
  *) usage; die "Unknown command: $1" ;;
esac
