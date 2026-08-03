# K3s CTF Lab

A CTFd-based capture-the-flag platform running on a 3-node k3s cluster, deployed entirely through Argo CD using an app-of-apps pattern. Push to `main` and the cluster reconciles to match — new challenges, policy changes, and platform updates all go through git.

## Architecture

```mermaid
flowchart TB
    subgraph git["GitHub: captflapper/ctf-lab"]
        repo[("git repo")]
    end

    subgraph cluster["k3s cluster (3 nodes, Cilium CNI)"]
        subgraph argocd_ns["argocd namespace"]
            root["ctf-lab-root\n(app-of-apps)"]
            proj["AppProject: ctf-lab"]
            appNS["ctf-namespaces"]
            appNP["ctf-network-policies"]
            appCTFd["ctfd"]
            appChal["ctf-challenges"]
        end

        subgraph ctfd_ns["ctfd namespace"]
            ctfd["CTFd"]
            mariadb[("MariaDB")]
            redis[("Redis")]
        end

        subgraph challenges_ns["challenges namespace (default-deny)"]
            web["web-sqli-easy"]
            crypto["crypto-basic"]
        end

        traefik["Traefik\n(kube-system)"]
    end

    player(("Player")) -->|HTTP| traefik
    traefik --> ctfd
    traefik -->|allowed by NetworkPolicy| web
    traefik -->|allowed by NetworkPolicy| crypto
    ctfd --> mariadb
    ctfd --> redis

    repo -.->|sync| root
    root --> appNS & appNP & appCTFd & appChal
    appNS -.creates.-> ctfd_ns
    appNS -.creates.-> challenges_ns
    appNP -.creates.-> challenges_ns
    appCTFd -.creates.-> ctfd
    appChal -.creates.-> web & crypto
    proj -.scopes.-> root
```

- **Argo CD** watches this repo. `argocd/bootstrap/root-app.yaml` is the one thing installed by hand (see `docs/CLUSTER-BOOTSTRAP.md`) — everything else is a child Application under `argocd/apps/`, which Argo CD discovers and syncs on its own.
- **CTFd** (the scoring platform) runs in its own namespace with persistent MariaDB and Redis.
- **Challenges** run in an isolated namespace with default-deny NetworkPolicy.
- **Cilium** replaces kube-proxy and is what actually *enforces* the NetworkPolicies below — k3s's default Flannel CNI does not enforce NetworkPolicy at all (see `docs/CLUSTER-BOOTSTRAP.md` for why and how this was migrated). Hubble (Cilium's flow visibility tool) is enabled, so the isolation below is something you can literally watch happen, not just YAML that's presumed to work.

## Isolation model

The `challenges` namespace starts from **default-deny** on both ingress and egress (`infra/network-policies/challenges-default-deny.yaml`), with two narrow exceptions layered on top:

| Policy | Allows |
|---|---|
| `challenges-allow-dns-egress` | Egress to `kube-system` on port 53 (UDP+TCP) — pods still need to resolve names |
| `challenges-allow-ingress` | Ingress from the `ctfd` namespace, and from `kube-system` (Traefik — this is what actually lets a player's browser reach a challenge, via Ingress) |

Everything else is blocked: a challenge pod cannot reach another challenge pod, cannot reach `monitoring`, and cannot reach anything outside the cluster. This matters because challenge apps are *intentionally vulnerable* — if `web-sqli-easy` gets fully compromised via its SQLi, the blast radius stops at that pod. It can't pivot to `crypto-basic`, can't reach CTFd's database, and can't be used as an egress point to the internet.

To verify this yourself (rather than trust the YAML):

```
kubectl exec -n challenges deploy/web-sqli-easy -- wget -qO- --timeout=3 http://crypto-basic
# should hang/fail — blocked by default-deny, no allow rule covers pod-to-pod

kubectl exec -n kube-system ds/cilium -- hubble observe --namespace challenges --verdict DROPPED
# shows the drop live
```

`ctfd` and `monitoring` namespaces don't yet have their own default-deny policies — only `challenges` does, since that's where untrusted/vulnerable code runs. Locking down the other two the same way is a natural next step.

## Repo layout

```
argocd/
  bootstrap/root-app.yaml    the one Application installed by hand — everything else follows from it
  projects/                  AppProject: scopes what this repo's Applications can touch
  apps/                      child Applications (namespaces, network-policies, ctfd, challenges)
infra/
  namespaces/                ctfd / challenges / monitoring namespace manifests
  network-policies/          default-deny + scoped allows for challenges
ctfd/                        Helm values + create-secret.sh for the CTFd Application
challenges/<name>/           app/ (Dockerfile + source), deployment.yaml, service.yaml,
                              ingress.yaml, challenge.yaml (CTF metadata), create-secret.sh
docs/CLUSTER-BOOTSTRAP.md    one-time, pre-GitOps cluster setup (CNI migration, Argo CD install)
```

## Setup

1. **Cluster prerequisite:** Cilium must already be installed (NetworkPolicy is meaningless on Flannel). See `docs/CLUSTER-BOOTSTRAP.md`.
2. **Install Argo CD and bootstrap the app-of-apps** (also in `docs/CLUSTER-BOOTSTRAP.md`):
   ```
   kubectl create namespace argocd
   kubectl apply -n argocd -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
   kubectl apply -f argocd/projects/ctf-lab-project.yaml
   kubectl apply -f argocd/bootstrap/root-app.yaml
   ```
3. **Create the secrets** (never stored in git — generated fresh, locally, against your cluster):
   ```
   ./ctfd/create-secret.sh
   ./challenges/web-sqli-easy/create-secret.sh
   ./challenges/crypto-basic/create-secret.sh
   ```
4. **Point DNS at the cluster.** No external DNS is set up for this lab — add entries to your hosts file (or local DNS) pointing `ctf.lab.local`, `web-sqli-easy.ctf.lab.local`, and `crypto-basic.ctf.lab.local` at any node IP (Traefik + k3s's ServiceLB answers on all three: `192.168.20.21/22/23`).
5. **Create the challenges in CTFd.** CTFd's challenge/flag database is application state, not something this repo GitOps-syncs — log into CTFd, create each challenge using the name/category/points/description from its `challenge.yaml`, and paste in the flag that `create-secret.sh` printed.

From here, everything is driven by git: `argocd sync` isn't something you run by hand day-to-day, Argo CD's `selfHeal`/`automated` sync policy handles it.

## Adding a new challenge

1. `mkdir challenges/<name>` with `app/` (your vulnerable app + `Dockerfile`), `deployment.yaml`, `service.yaml`, `ingress.yaml`, `challenge.yaml`, and a `create-secret.sh` following the pattern of the two existing challenges.
2. Add a matrix entry to `.github/workflows/build-challenges.yml` so CI builds and pushes its image.
3. Push. `ctf-challenges` (the Argo Application in `argocd/apps/challenges.yaml`) already recurses over `challenges/`, so the new directory is picked up automatically — no Argo CD changes needed.
4. Run its `create-secret.sh` against the cluster, and add the challenge to CTFd's admin UI with the printed flag.
