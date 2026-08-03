#!/usr/bin/env bash
# Generates the web-sqli-easy-flag Secret the Deployment reads FLAG from.
# Run once against the cluster, then copy the printed flag into CTFd's
# admin UI when creating this challenge (see challenge.yaml for the
# rest of the metadata). Nothing here is committed to git.
set -euo pipefail

NAMESPACE=challenges
FLAG="flag{$(openssl rand -hex 16)}"

kubectl create secret generic web-sqli-easy-flag -n "$NAMESPACE" \
  --from-literal=FLAG="$FLAG" \
  --dry-run=client -o yaml | kubectl apply -f -

echo "web-sqli-easy-flag created. Flag (add to CTFd manually): $FLAG"
