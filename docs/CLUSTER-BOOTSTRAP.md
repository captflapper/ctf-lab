# Cluster Bootstrap

This document records the one-time, imperative steps required to prepare the cluster before Argo CD takes over via GitOps. None of this is managed by Argo CD itself — it's the bootstrap that makes GitOps possible in the first place.

## Cluster audit

- k3s version: `v1.36.2+k3s1`
- Nodes: 3, all `control-plane,etcd` (stacked HA control plane) — `k3s-pve` (192.168.20.21), `k3s-node1` (192.168.20.22), `k3s-node2` (192.168.20.23)
- Pod CIDR: `10.42.0.0/16` (k3s default), Service CIDR: `10.43.0.0/16` (k3s default)
- Ingress path: Traefik + k3s's built-in ServiceLB — `LoadBalancer` services get external IPs equal to all node IPs, no MetalLB needed
- CNI at audit time: Flannel (k3s default) — does **not** enforce `NetworkPolicy`, which is why it was migrated to Cilium below before any namespace-isolation manifests were written

## CNI migration: Flannel → Cilium

Done once, directly on the cluster nodes via SSH (not via this repo).

1. Install Helm on one control node:
   ```
   curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
   ```

2. On **all three nodes**, add to `/etc/systemd/system/k3s.service`'s `ExecStart` (after the existing args):
   ```
   '--flannel-backend=none' \
   '--disable-network-policy' \
   '--disable-kube-proxy' \
   ```
   Then `systemctl daemon-reload && systemctl restart k3s` on each node. Nodes go `NotReady` until Cilium is installed — this is expected, since no node has a working CNI in the gap. The k3s control plane (apiserver/etcd) is embedded in the k3s process, not a pod, so it stays available throughout.

3. Install Cilium (kube-proxy replacement + Hubble) from a node with `KUBECONFIG=/etc/rancher/k3s/k3s.yaml`:
   ```
   helm repo add cilium https://helm.cilium.io/
   helm repo update
   helm install cilium cilium/cilium --version 1.20.0 --namespace kube-system \
     --set kubeProxyReplacement=true \
     --set k8sServiceHost=192.168.20.21 \
     --set k8sServicePort=6443 \
     --set ipam.operator.clusterPoolIPv4PodCIDRList='{10.42.0.0/16}' \
     --set hubble.enabled=true \
     --set hubble.relay.enabled=true \
     --set hubble.ui.enabled=true \
     --set operator.replicas=1
   ```

4. **Known gotcha:** leftover `flannel.1` and `cni0` interfaces (and their per-node `10.42.x.0/24` routes) survive the k3s restart and will conflict with Cilium's own VXLAN routing — symptoms are pods stuck in `ContainerCreating` with `unable to create endpoint` / `Cilium API client timeout` errors, and existing pods (coredns, metrics-server, traefik) getting `no route to host` when reaching ClusterIPs. Fix, on each node:
   ```
   ip link delete flannel.1
   ip link delete cni0
   rm -f /var/lib/rancher/k3s/agent/etc/cni/net.d/10-flannel.conflist
   ```
   Then delete the Cilium agent/operator pods to force a clean re-reconcile, and delete any pods that were already running before the migration (they can be left with stale networking state — coredns, metrics-server, and traefik all needed this):
   ```
   kubectl delete pods -n kube-system -l k8s-app=cilium
   kubectl delete pods -n kube-system -l io.cilium/app=operator
   kubectl delete pods -n kube-system -l k8s-app=kube-dns
   kubectl delete pods -n kube-system -l app.kubernetes.io/name=traefik
   kubectl delete pods -n kube-system -l k8s-app=metrics-server
   ```

5. Verify all 3 nodes are `Ready` and `cilium-dbg status` is healthy. **Before trusting NetworkPolicy for anything real, prove enforcement is actually live** — this cost real debugging time to get right, don't skip it:
   ```
   kubectl create namespace netpol-test
   kubectl run web --image=nginx:alpine -n netpol-test --restart=Never --labels=app=web --port=80
   kubectl expose pod web -n netpol-test --port=80
   kubectl run client --image=busybox:1.36 -n netpol-test --restart=Never --command -- sleep 3600
   kubectl exec -n netpol-test client -- wget -q -T5 -O- http://web   # should succeed
   kubectl apply -f - <<'EOF'
   apiVersion: networking.k8s.io/v1
   kind: NetworkPolicy
   metadata: {name: deny-all, namespace: netpol-test}
   spec: {podSelector: {}, policyTypes: [Ingress, Egress]}
   EOF
   kubectl exec -n netpol-test client -- wget -q -T5 -O- http://web   # should now fail
   kubectl delete namespace netpol-test
   ```

## Argo CD install (run after this repo is pushed — Argo CD is pull-based and has nothing to sync until then)

```
kubectl create namespace argocd
kubectl apply -n argocd -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
kubectl apply -f argocd/projects/ctf-lab-project.yaml
kubectl apply -f argocd/bootstrap/root-app.yaml
```

From there, Argo CD syncs everything else in this repo (namespaces, network policies, CTFd, challenges) automatically on every push to `main`.
