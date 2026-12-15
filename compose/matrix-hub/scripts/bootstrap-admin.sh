#!/usr/bin/env bash
set -Eeuo pipefail

: "${MATRIX_ADMIN_USERNAME:?Set MATRIX_ADMIN_USERNAME in .env}"
: "${MATRIX_ADMIN_PASSWORD:?Set MATRIX_ADMIN_PASSWORD in .env}"

if [[ ! "$MATRIX_ADMIN_USERNAME" =~ ^[A-Za-z0-9._=-]+$ ]]; then
  echo "MATRIX_ADMIN_USERNAME contains unsupported characters." >&2
  exit 1
fi

if [[ "$MATRIX_ADMIN_PASSWORD" == "replace-with-a-long-random-password" ]]; then
  echo "Set a real MATRIX_ADMIN_PASSWORD in .env before starting the stack." >&2
  exit 1
fi

password_file="$(mktemp)"
chmod 600 "$password_file"
trap 'rm -f "$password_file"' EXIT
printf '%s' "$MATRIX_ADMIN_PASSWORD" > "$password_file"
unset MATRIX_ADMIN_PASSWORD

echo "Creating initial administrator @${MATRIX_ADMIN_USERNAME}..."
register_new_matrix_user \
  --config /config/homeserver.yaml \
  --user "$MATRIX_ADMIN_USERNAME" \
  --password-file "$password_file" \
  --admin \
  --exists-ok \
  http://synapse:8008
