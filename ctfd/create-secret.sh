#!/usr/bin/env bash
# Generates the ctfd-secrets Secret CTFd's Helm values reference
# (env.existingSecret / mariadb.auth.existingSecret / redis.auth.existingSecret).
# Run this once against the cluster before (or after — CTFd will just
# crashloop until it exists) Argo CD syncs the ctfd Application.
#
#   ./create-secret.sh
#
# Nothing here is committed to git; every value is freshly random each run.
set -euo pipefail

NAMESPACE=ctfd
RELEASE_NAME=ctfd   # must match helm.releaseName in argocd/apps/ctfd.yaml

SECRET_KEY=$(openssl rand -hex 32)
MARIADB_ROOT_PASSWORD=$(openssl rand -base64 24)
MARIADB_PASSWORD=$(openssl rand -base64 24)
REDIS_PASSWORD=$(openssl rand -base64 24)

DATABASE_URL="mysql+pymysql://ctfd:${MARIADB_PASSWORD}@${RELEASE_NAME}-mariadb.${NAMESPACE}/ctfd"
REDIS_URL="redis://:${REDIS_PASSWORD}@${RELEASE_NAME}-redis.${NAMESPACE}"

kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -

kubectl create secret generic ctfd-secrets -n "$NAMESPACE" \
  --from-literal=SECRET_KEY="$SECRET_KEY" \
  --from-literal=mariadb-root-password="$MARIADB_ROOT_PASSWORD" \
  --from-literal=mariadb-password="$MARIADB_PASSWORD" \
  --from-literal=redis-password="$REDIS_PASSWORD" \
  --from-literal=DATABASE_URL="$DATABASE_URL" \
  --from-literal=REDIS_URL="$REDIS_URL" \
  --dry-run=client -o yaml | kubectl apply -f -

echo "ctfd-secrets created/updated in namespace $NAMESPACE"
