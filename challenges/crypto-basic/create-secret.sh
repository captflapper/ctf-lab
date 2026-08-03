#!/usr/bin/env bash
# Generates the crypto-basic-flag Secret the Deployment reads FLAG and
# XOR_KEY from. Run once against the cluster, then copy the printed flag
# into CTFd's admin UI when creating this challenge (see challenge.yaml
# for the rest of the metadata). Nothing here is committed to git.
set -euo pipefail

NAMESPACE=challenges
FLAG="flag{$(openssl rand -hex 16)}"
XOR_KEY=$(openssl rand -hex 2)   # short key on purpose — this is the "basic" challenge

kubectl create secret generic crypto-basic-flag -n "$NAMESPACE" \
  --from-literal=FLAG="$FLAG" \
  --from-literal=XOR_KEY="$XOR_KEY" \
  --dry-run=client -o yaml | kubectl apply -f -

echo "crypto-basic-flag created. Flag (add to CTFd manually): $FLAG"
