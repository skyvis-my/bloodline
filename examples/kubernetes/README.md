# Rolling out the distroless catalog

This opt-in example runs three stateless catalog workers in the
`bloodline-catalog` namespace behind an internal Service. The sample exposes
public data. Keep the Service private and use a cluster that enforces
NetworkPolicy and supports the native `preStop.sleep` lifecycle action.

1. Build [the catalog image](../docker/Catalog.Dockerfile) from the repository root.
   Publish it to a registry approved by your cluster policy. Set the
   `newName` and `digest` fields in the [image override](kustomization.yaml)
   and remove `newTag` before applying it. The checked-in registry is a
   placeholder.
2. Review the namespace selector in [networkpolicy.yaml](networkpolicy.yaml).
   It permits callers from namespaces labelled `bloodline.io/consume-catalog=true`.
   The fourth catalog argument, `pod`, makes port 18670 reachable on the pod IP.
   Omit that argument for the default loopback listener.
3. Render the manifests and check them against your cluster before applying.

```sh
kubectl kustomize examples/kubernetes
kubectl apply --dry-run=server -k examples/kubernetes
kubectl apply -k examples/kubernetes
kubectl -n bloodline-catalog rollout status deployment/catalog --timeout=5m
```

Each worker reads its 64 MiB memory limit and runs as UID 65532 with a read-only
root filesystem, no Linux capabilities and no mounted service account token.
The image uses the C.UTF-8 locale and a digest-pinned minimal glibc runtime.
Scan the built image before publishing it and refresh the base digest when
upstream publishes security fixes.
The scheduler needs capacity for a fourth pod during updates. The disruption
budget requires two available pods during voluntary evictions.

The rollout keeps the old pods until a replacement has been ready for five
seconds. Startup and readiness use `/health/ready`. Memory pressure can cause a
probe to miss, so this sample avoids restarting a worker solely because it
temporarily refused traffic. A process exit still triggers restart.

On termination the kubelet waits five seconds for endpoint changes to propagate
before sending SIGTERM. The catalog then allows up to three seconds to drain
inside the 15-second grace period. The hook runs outside the image. No shell or
sleep binary is needed. Clients should still handle an interrupted connection.
If the rollout fails, inspect pod events and use
`kubectl -n bloodline-catalog rollout undo deployment/catalog` to restore
the previous revision.
