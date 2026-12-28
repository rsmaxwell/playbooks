#!/usr/bin/env bash
# Flyway schema migrations for the installed Diaries production stack (0107-FEAT).
#
# The Responder only validates its schema at start (and exits if it is not ready); this command is the separate,
# explicit migration step. It runs MigrateDatabase from a Responder image in a one-off container on the database's
# Docker network, with config/responder/migrate.json (0109: the migration/owner account plus the runtime account;
# the running Responder's responder.json has only the runtime account).
#
# Usage (from the production project directory or its scripts directory):
#   migrate-db.sh info            [--image IMAGE]
#   migrate-db.sh validate        [--image IMAGE]
#   migrate-db.sh accounts        [--image IMAGE]      create/update the runtime role and its password (0109)
#   migrate-db.sh check-baseline  [--image IMAGE]      equivalence check; writes data/schema-checks/equivalence-*.txt
#   migrate-db.sh baseline        --report FILE [--image IMAGE]   once only: database backup, then register version 1
#   migrate-db.sh migrate         [--image IMAGE]      backup, stop the Responder, accounts, migrate (re-grants), start
#   migrate-db.sh after-restore   [--image IMAGE]      accounts + migrate, no backup, no restart (restore scripts)
#
# IMAGE defaults to the image of the running diaries-responder container. Use --image with the NEW Responder image
# before deploying it, so the schema is ready when it starts. `migrate` restarts the existing Responder container;
# a migration that the running (older) Responder cannot work with needs a maintenance window instead: stop, migrate,
# then deploy the new image.
#
# 0111: the Responder JAR is a Spring Boot JAR, so MigrateDatabase starts through Boot's PropertiesLauncher; this
# needs a Responder image from 0111 (0.0.9-build-126) onwards.
#
# 0109: every migrate ends with the Responder's afterMigrate callback, which grants the runtime account its data
# rights (needed again after any restore: backups are taken with --no-privileges). "accounts" needs a Responder image
# from 0109 onwards.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
COMPOSE_FILE="${PROJECT_DIR}/compose.yaml"
ENV_FILE="${PROJECT_DIR}/.env"
CONFIG_FILE="${PROJECT_DIR}/config/responder/migrate.json"
CHECK_DIR="${PROJECT_DIR}/data/schema-checks"
DB_SERVICE="${DIARIES_DB_SERVICE:-diaries-db}"
RESPONDER_SERVICE="${DIARIES_RESPONDER_SERVICE:-diaries-responder}"
APP_JAR=/opt/diaries/lib/diaries-responder.jar
TOOL=com.rsmaxwell.diaries.responder.MigrateDatabase
LAUNCHER=org.springframework.boot.loader.launch.PropertiesLauncher

usage() { sed -n '2,25p' "$0" >&2; exit 2; }
[[ $# -ge 1 ]] || usage
COMMAND="$1"; shift
IMAGE=""; REPORT=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --image) IMAGE="${2:?}"; shift 2 ;;
        --report) REPORT="${2:?}"; shift 2 ;;
        *) usage ;;
    esac
done

[[ -f "${COMPOSE_FILE}" && -f "${ENV_FILE}" && -f "${CONFIG_FILE}" ]] \
    || { echo "ERROR: Diaries runtime files are incomplete under ${PROJECT_DIR}." >&2; exit 1; }
cd "${PROJECT_DIR}"
compose() { docker compose --file "${COMPOSE_FILE}" --env-file "${ENV_FILE}" "$@"; }

DB_CONTAINER="$(compose ps -q "${DB_SERVICE}")"
[[ -n "${DB_CONTAINER}" ]] || { echo "ERROR: database service '${DB_SERVICE}' is not running." >&2; exit 1; }
NETWORK="$(docker inspect -f '{{range $name, $_ := .NetworkSettings.Networks}}{{$name}} {{end}}' "${DB_CONTAINER}" | awk '{print $1}')"
DB_NAME="$(compose exec -T "${DB_SERVICE}" printenv POSTGRES_DB)"
DB_USERNAME="$(compose exec -T "${DB_SERVICE}" printenv POSTGRES_USER)"
if [[ -z "${IMAGE}" ]]; then
    # -a: also a stopped Responder (the restore scripts stop it before calling after-restore).
    RESPONDER_CONTAINER="$(compose ps -a -q "${RESPONDER_SERVICE}")"
    [[ -n "${RESPONDER_CONTAINER}" ]] || { echo "ERROR: no ${RESPONDER_SERVICE} container; give --image." >&2; exit 1; }
    IMAGE="$(docker inspect -f '{{.Config.Image}}' "${RESPONDER_CONTAINER}")"
fi
mkdir -p "${CHECK_DIR}"
echo "Database:  ${DB_NAME} (service ${DB_SERVICE}, network ${NETWORK})"
echo "Image:     ${IMAGE}"
echo "Command:   ${COMMAND}"
echo

tool() {
    docker run --rm --network "${NETWORK}" \
        -v "${CONFIG_FILE}:/config/responder.json:ro" -v "${CHECK_DIR}:/checks:ro" \
        --entrypoint java "${IMAGE}" -Dloader.main="${TOOL}" -cp "${APP_JAR}" "${LAUNCHER}" \
        --config /config/responder.json "$@"
}
backup() {
    echo "Database backup before ${COMMAND}:"
    "${SCRIPT_DIR}/backup-db-to-binary.sh"
    echo
}

case "${COMMAND}" in
    info|validate|accounts)
        tool "${COMMAND}" ;;
    after-restore)
        tool accounts
        tool migrate ;;
    check-baseline)
        WORK="$(mktemp -d)"; trap 'rm -rf "${WORK}"' EXIT
        docker run --rm --entrypoint cat "${IMAGE}" /opt/diaries/bin/verify-schema-equivalence.sh > "${WORK}/check.sh"
        tool print-baseline > "${WORK}/V1__baseline.sql"
        REPORT_FILE="${CHECK_DIR}/equivalence-${DB_NAME}-$(date -u +%Y%m%d-%H%M%SZ).txt"
        bash "${WORK}/check.sh" "${DB_CONTAINER}" "${DB_USERNAME}" "${DB_NAME}" "${WORK}/V1__baseline.sql" "${REPORT_FILE}"
        echo "Report: ${REPORT_FILE}" ;;
    baseline)
        [[ -n "${REPORT}" ]] || { echo "ERROR: baseline needs --report data/schema-checks/equivalence-*.txt" >&2; exit 1; }
        REPORT_PATH="$(cd "$(dirname "${REPORT}")" && pwd)/$(basename "${REPORT}")"
        [[ "$(dirname "${REPORT_PATH}")" == "${CHECK_DIR}" && -f "${REPORT_PATH}" ]] \
            || { echo "ERROR: the report must be a file in ${CHECK_DIR}" >&2; exit 1; }
        backup
        tool baseline --equivalence-report "/checks/$(basename "${REPORT_PATH}")" ;;
    migrate)
        backup
        RESTART=no
        if [[ -n "$(compose ps -q --status running "${RESPONDER_SERVICE}")" ]]; then
            compose stop "${RESPONDER_SERVICE}"; RESTART=yes
        fi
        status=0
        tool accounts || status=$?
        [[ "${status}" -ne 0 ]] || tool migrate || status=$?
        if [[ "${RESTART}" == yes ]]; then compose start "${RESPONDER_SERVICE}"; fi
        exit "${status}" ;;
    *) usage ;;
esac
