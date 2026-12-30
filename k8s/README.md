# Kubernetes (production)

What runs in the cluster today: **Rails web** and its **Sidekiq** worker with
**Postgres**, the **embeddings** service, **RabbitMQ** and **Qdrant**, reached
through the Pi's **Traefik** at https://www.cohortly.co.in. Sidekiq borrows
reptrack's Redis for now (db 2, set in `rails.yaml`'s `rails-config`). S3 (RustFS) runs
outside this repo as its own container on the Pi; Rails finds it through the
`s3-secrets` Secret.

## How a deploy works

```
merge to main
  → CI checks pass (scan_ruby, scan_js, lint, rspec, pytest)
  → CI deploy job: build both images (arm64, on the Pi runner)
                   push ghcr.io/moin-a/cohortly-embeddings:<commit>
                   and  ghcr.io/moin-a/cohortly:<commit> (Rails)
                   write that tag into k8s/kustomization.yaml, commit to main
  → Argo CD (in the cluster) notices k8s/ changed, runs Kustomize on it,
    and applies the result: the pods restart on the new images
```

CI never talks to the cluster. Git is the record of what should run, and Argo CD
makes the cluster match it.

## The files

| File | What it is |
|---|---|
| `kustomization.yaml` | the list of files to apply, the namespace, and which image tag to run |
| `namespace.yaml` | the `cohortly` namespace everything lives in |
| `ingress.yaml` | Traefik routes for Cohortly's domain: everything → Rails (the embeddings service is internal; Rails forwards searches) |
| `rails.yaml` | Rails web (runs `db:prepare` when it starts), the Sidekiq worker, and their shared settings |
| `postgres.yaml` | Postgres for Rails, with its own disk |
| `embeddings.yaml` | the Python service |
| `rabbitmq.yaml`, `qdrant.yaml` | backing services, each with its own disk |
| `../argocd/application.yaml` | tells Argo CD to watch `k8s/` on `main` |
| `../argocd/webhook-route.yaml` | Traefik route for `/api/webhook` → Argo CD (applied by hand) |

See what Kustomize produces (exactly what Argo CD applies):

```
kubectl kustomize k8s
```

## One-time setup on the Pi

**1. k3s.** The Pi already runs k3s with its bundled Traefik, which serves the
other apps on ports 80/443. Keep Traefik: Cohortly is reached through it (see
`ingress.yaml`), so don't reinstall k3s. Check the cluster is up:

```
kubectl get nodes                      # the Pi should be Ready
kubectl -n kube-system get svc traefik # Traefik is running
```

If `kubectl` doesn't work as your user yet:

```
mkdir -p ~/.kube
sudo cp /etc/rancher/k3s/k3s.yaml ~/.kube/config
sudo chown "$USER" ~/.kube/config
```

**2. Argo CD.** Skip this if it's already installed (`kubectl get ns argocd`);
Cohortly is then just one more Application in it. Otherwise:

```
kubectl create namespace argocd
kubectl apply -n argocd -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
kubectl -n argocd get pods            # wait until all are Running
```

**3. Create the secrets** (never committed):

```
kubectl create namespace cohortly

# The Gemini key: the GEMINI_API_KEY line in .env
kubectl -n cohortly create secret generic embeddings-secrets \
  --from-literal=GEMINI_API_KEY='paste-the-key-here'

# Rails: the contents of config/master.key
kubectl -n cohortly create secret generic rails-secrets \
  --from-literal=RAILS_MASTER_KEY='paste-the-key-here'

# Postgres: any new password. Hex only, because it goes inside DATABASE_URL.
kubectl -n cohortly create secret generic postgres-secrets \
  --from-literal=POSTGRES_PASSWORD="$(openssl rand -hex 24)"

# S3: where the RustFS container is, and its keys. The endpoint must be the
# public address, because the browser and ffmpeg load presigned URLs built on it.
kubectl -n cohortly create secret generic s3-secrets \
  --from-literal=S3_ENDPOINT='https://media.cohortly.co.in' \
  --from-literal=S3_ACCESS_KEY='the RustFS access key' \
  --from-literal=S3_SECRET_KEY='the RustFS secret key'
```

Optional, for the Sidekiq dashboard at https://www.cohortly.co.in/sidekiq
(without it, the dashboard lets nobody in):

```
kubectl -n cohortly create secret generic sidekiq-web-secrets \
  --from-literal=SIDEKIQ_WEB_USER='admin' \
  --from-literal=SIDEKIQ_WEB_PASSWORD="$(openssl rand -hex 16)"
```

Optional, for live streaming through Cloudflare Realtime (SFU). Both values
come from the Realtime app in the Cloudflare dashboard. `read -s` keeps the
token out of your shell history:

```
read -s "APP_TOKEN?Cloudflare App token: "; echo
kubectl -n cohortly create secret generic cloudflare-realtime-secrets \
  --from-literal=CLOUDFLARE_REALTIME_APP_ID='the app id' \
  --from-literal=CLOUDFLARE_REALTIME_APP_TOKEN="$APP_TOKEN"
unset APP_TOKEN
```

So that the embeddings service can check who is signed in, it and Rails share
the key that signs access tokens. Without this Secret, search refuses everyone:

```
kubectl -n cohortly create secret generic jwt-secrets \
  --from-literal=JWT_SECRET="$(openssl rand -hex 32)"
kubectl -n cohortly rollout restart deploy/rails-web deploy/embeddings
```

Changing it later is safe: the app renews everyone's token by itself.

Rails and Sidekiq don't start until `s3-secrets` exists. After the first
deploy, create the bucket and let the React app upload and play class recordings.
It's safe to run again, and needed if the app's address changes:

```
kubectl -n cohortly exec deploy/rails-web -- ./bin/rails video_storage:setup
```

Postgres sets its password only the first time it starts on an empty disk, so
create `postgres-secrets` before Argo CD first syncs, and don't change it later.

**4. Point Argo CD at this repo:**

```
kubectl apply -f argocd/application.yaml
```

Argo CD now creates everything in `k8s/`. Until the first deploy has pushed an
image, the embeddings and rails-web pods show `ImagePullBackOff`; that's expected.

**5. Make the images public** after the first deploy job has run: on GitHub,
open your profile → Packages → `cohortly-embeddings` → Package settings →
Change visibility → Public. Do the same for `cohortly` (Rails). (New packages start private, and the cluster has no
credentials to pull private ones.)

## Instant deploys (GitHub webhook)

Without this, Argo CD checks GitHub every 3 minutes. With it, GitHub tells Argo
CD about each push, and the sync starts within seconds.

Traefik sends only `/api/webhook` on Cohortly's hostname to Argo CD (see
`argocd/webhook-route.yaml`), so Cohortly's hostname must be reachable from the
internet over HTTPS, e.g. with a Cloudflare Tunnel pointing at the Pi's Traefik
(port 80), or port forwarding plus a domain and certificate.

**0. Add the route** (once; set the real hostname in the file first):

```
kubectl apply -f argocd/webhook-route.yaml
```

**1. Pick a webhook secret and give it to Argo CD:**

```
SECRET=$(openssl rand -hex 20); echo "$SECRET"     # keep this for step 2
kubectl -n argocd patch secret argocd-secret \
  -p "{\"stringData\": {\"webhook.github.secret\": \"$SECRET\"}}"
```

**2. Add the webhook on GitHub:** repo → Settings → Webhooks → Add webhook

| Field | Value |
|---|---|
| Payload URL | `https://www.cohortly.co.in/api/webhook` |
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
# Search goes through Rails (signed in, and a member of the cohort):
curl -X POST http://<pi-ip>/api/media_files/3/transcript_search -H 'Host: www.cohortly.co.in' \
  -H 'Authorization: Bearer <access token>' \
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
