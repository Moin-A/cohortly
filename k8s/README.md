# Kubernetes (production)

What runs in the cluster today: the nginx **gateway**, the **embeddings**
service, **RabbitMQ** and **Qdrant**. Rails, Sidekiq, Postgres, Redis and S3 are
added later, one at a time.

## How a deploy works

```
merge to main
  → CI checks pass (scan_ruby, scan_js, lint, rspec, pytest)
  → CI deploy job: build the embeddings image (arm64, on the Pi runner)
                   push it to ghcr.io/moin-a/cohortly-embeddings:<commit>
                   write that tag into k8s/kustomization.yaml, commit to main
  → Argo CD (in the cluster) notices k8s/ changed, runs Kustomize on it,
    and applies the result: the embeddings pod restarts on the new image
```

CI never talks to the cluster. Git is the record of what should run, and Argo CD
makes the cluster match it.

## The files

| File | What it is |
|---|---|
| `kustomization.yaml` | the list of files to apply, the namespace, and which image tag to run |
| `namespace.yaml` | the `cohortly` namespace everything lives in |
| `gateway.yaml` + `nginx.conf` | nginx routing `/media_files/{id}/search` to embeddings |
| `embeddings.yaml` | the Python service |
| `rabbitmq.yaml`, `qdrant.yaml` | backing services, each with its own disk |
| `../argocd/application.yaml` | tells Argo CD to watch `k8s/` on `main` |

See what Kustomize produces (exactly what Argo CD applies):

```
kubectl kustomize k8s
```

## One-time setup on the Pi

**1. Install k3s without Traefik**, so the nginx gateway can use port 80:

```
curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC="--disable traefik" sh -
sudo k3s kubectl get nodes            # should show the Pi as Ready
```

To use plain `kubectl` as your user:

```
mkdir -p ~/.kube
sudo cp /etc/rancher/k3s/k3s.yaml ~/.kube/config
sudo chown "$USER" ~/.kube/config
```

**2. Install Argo CD:**

```
kubectl create namespace argocd
kubectl apply -n argocd -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
kubectl -n argocd get pods            # wait until all are Running
```

**3. Create the secret** (never committed; replace the value with the real
Gemini key from `.env`'s `GEMINI_API_KEY`):

```
kubectl create namespace cohortly
kubectl -n cohortly create secret generic embeddings-secrets \
  --from-literal=GEMINI_API_KEY='paste-the-key-here'
```

**4. Point Argo CD at this repo:**

```
kubectl apply -f argocd/application.yaml
```

Argo CD now creates everything in `k8s/`. Until the first deploy has pushed an
image, the embeddings pod shows `ImagePullBackOff`; that's expected.

**5. Make the image public** after the first deploy job has run: on GitHub,
open your profile → Packages → `cohortly-embeddings` → Package settings →
Change visibility → Public. (New packages start private, and the cluster has no
credentials to pull private ones.)

## Instant deploys (GitHub webhook)

Without this, Argo CD checks GitHub every 3 minutes. With it, GitHub tells Argo
CD about each push, and the sync starts within seconds.

The gateway forwards only `/api/webhook` to Argo CD (see `nginx.conf`), so the
Pi's gateway must be reachable from the internet over HTTPS, e.g. with a
Cloudflare Tunnel pointing at the Pi's port 80, or port forwarding plus a
domain and certificate.

**1. Pick a webhook secret and give it to Argo CD:**

```
SECRET=$(openssl rand -hex 20); echo "$SECRET"     # keep this for step 2
kubectl -n argocd patch secret argocd-secret \
  -p "{\"stringData\": {\"webhook.github.secret\": \"$SECRET\"}}"
```

**2. Add the webhook on GitHub:** repo → Settings → Webhooks → Add webhook

| Field | Value |
|---|---|
| Payload URL | `https://<your-public-address>/api/webhook` |
| Content type | `application/json` |
| Secret | the value from step 1 |
| Events | Just the push event |

GitHub sends a test ping when you save; a green tick under Recent Deliveries
means Argo CD received it. Requests without the right secret are rejected by
Argo CD, so the public path can't be used to trigger syncs by anyone else.

## Checking on it

```
kubectl -n cohortly get pods
kubectl -n cohortly logs deploy/embeddings
curl -X POST http://<pi-ip>/media_files/3/search \
  -H 'Content-Type: application/json' -d '{"query": "budget"}'
```

Argo CD's dashboard:

```
kubectl -n argocd port-forward svc/argocd-server 8080:443
# open https://localhost:8080 — user "admin", password from:
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
```

## Adding a service later

1. Write its YAML in `k8s/` (a Deployment or StatefulSet, plus a Service).
2. Add the file to `resources:` in `kustomization.yaml`.
3. If CI builds its image, add it to `images:` and to the deploy job.
4. Merge to `main`. Argo CD applies it.

Don't change the cluster with `kubectl apply` or `kubectl edit` directly:
Argo CD's self-heal puts it back to what git says.
