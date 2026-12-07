#!/usr/bin/env bash
# Generates the dev JWT RSA key pair in secrets/ (git-ignored). Never overwrites an existing private key.
set -euo pipefail
umask 077

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
dir="$root/secrets"
priv="$dir/jwt-private.pem"
pub="$dir/jwt-public.pem"

mkdir -p "$dir"
chmod 700 "$dir"

if [[ ! -f "$priv" && -f "$pub" ]]; then
  echo "orphan secrets/jwt-public.pem: delete it and rerun" >&2
  exit 1
fi

if [[ -f "$priv" ]]; then
  echo "secrets/jwt-private.pem already exists; leaving it untouched."
else
  tmp="$(mktemp "$dir/.jwt-private.XXXXXX")"
  trap 'rm -f "$tmp"' EXIT
  openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$tmp" 2>/dev/null
  chmod 600 "$tmp"
  mv "$tmp" "$priv"
  echo "Generated secrets/jwt-private.pem"
fi

if [[ -f "$pub" ]]; then
  echo "secrets/jwt-public.pem already exists."
else
  openssl pkey -in "$priv" -pubout -out "$pub"
  echo "Derived secrets/jwt-public.pem"
fi
