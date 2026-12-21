# ADR-0012: Privileged Pod Security Admission on the monitoring namespace (FluentBit host log access)

**Status:** Accepted
**Date:** 2026-12-21
**Context:** FluentBit runs as a DaemonSet on every node and must read host logs at `/var/log` (hostPath). Kubernetes Pod Security Admission (PSA) `baseline` forbids hostPath volumes, so a `baseline` or `restricted` enforce level on the `monitoring` namespace would block the DaemonSet. The other observability workloads (Prometheus, Grafana, Loki, Alertmanager, kube-state-metrics) can meet `restricted`. The `tracing` namespace (Zipkin) is `baseline`. Backlog: PETPLAT-59.
**Decision:** Set `pod-security.kubernetes.io/enforce: privileged` on `monitoring` only, and keep `warn: restricted` so violations are still reported. Compensating controls on the FluentBit pod: no privileged flag, all capabilities dropped, `allowPrivilegeEscalation: false`, read-only root filesystem, and hostPath limited to `/var/log` (read-only) and a dedicated state directory. The ClusterRole is read-only (`get`/`list`/`watch` on pods and namespaces). Runs as UID 0 to read host log files; this is the one remaining root container. The other monitoring workloads keep `runAsNonRoot`.
**Consequences:**
- Positive: log collection works without weakening any other namespace. The exception is scoped to one namespace and documented here.
- Negative: anyone who can create pods in `monitoring` can request privileged pods. Restrict RBAC on that namespace. A future change can narrow the exception by moving FluentBit to a dedicated namespace with `privileged` and the rest of monitoring at `restricted`.
- Revisit when FluentBit can run non-root (for example through a CRI log-reading alternative), or when logs are collected from a node agent that needs no hostPath.
