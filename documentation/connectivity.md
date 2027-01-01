# Istio Connectivity

- Istio runs in ambient mode
- most application namespaces are ambient-enrolled
- one shared waypoint provides L7 handling for enrolled services
- that shared waypoint lives in `istio-waypoints`
- Envoy Gateway uses a split control plane and data plane

## Components

- `istiod`: control plane in `istio-system`
- `istio-cni`: ambient redirection setup on nodes
- `ztunnel`: one pod per node for L4 ambient transport, identity, and HBONE/mTLS
- `waypoint`: shared Envoy waypoint in `istio-waypoints` for L7 policy, routing, and HTTP/gRPC telemetry
- `envoy-gateway`: controller in `envoy-gateway-system`
- `gateway`: Envoy Gateway proxy in `gateway`
- `tailscale-operator`: deploys the `gateway-vip` connector, which publishes the Kubernetes API VIP and the Envoy Gateway VIP and is the tailnet exit node

In sidecar mode, one Envoy sidecar did both jobs. In ambient mode, those roles
are split:

- `ztunnel`: secure L4 transport
- `waypoint`: L7 processing

The waypoint is still an ordinary Kubernetes proxy workload:

- it runs as ordinary Envoy pods
- Kubernetes can schedule those pods on any node
- it is reached through a normal Kubernetes `Service`

It is not the edge API gateway. In this cluster:

- `gateway` is the north-south ingress proxy
- `waypoint` is the internal east-west L7 proxy

## Namespace Model

Connectivity roles:

- application namespaces: ambient-enrolled and configured to use the shared waypoint
- `gateway`: ambient-enrolled ingress data plane
- `istio-waypoints`: hosts the shared waypoint and stays outside ambient
- `envoy-gateway-system`: hosts the Envoy Gateway controller and stays outside ambient
- `keda`: stays outside ambient because the Kubernetes aggregated external metrics API calls the KEDA metrics adapter directly
- `metrics-server`: pods stay outside ambient because the Kubernetes aggregated resource metrics API calls metrics-server directly
- `longhorn-system`: stays outside ambient because Longhorn admission webhook, CSI, and storage control-plane paths must remain direct Kubernetes/Longhorn traffic
- `tailscale`: stays outside ambient because Connector and TUN-mode proxy pods configure netfilter in the pod network namespace

The mesh AuthorizationPolicy guard checks ambient Services, but it skips explicitly annotated Services whose
currently selected pods all opt out with `istio.io/dataplane-mode=none`. This covers pod-level platform
exceptions such as `metrics-server` without requiring a misleading Service policy for non-ambient endpoints.
The Kyverno admission, background, and reports controllers need read access to Istio `AuthorizationPolicy`
resources so the guard can count existing Service `targetRefs` and workload selector policies during admission
and reports scans.

Six more Kyverno guards protect the mesh:

- `require-workload-authorization-policy`: each mesh pod needs an ALLOW policy whose `selector` matches its labels. Host-network, opted-out and Job pods are skipped.
- `require-authorization-policy-callers`: each ALLOW rule names principals or namespaces.
- `require-strict-peer-authentication`: no `PeerAuthentication` weakens `STRICT`, also not on one port.
- `restrict-mesh-opt-outs`: no pod in an ambient namespace sets `istio.io/dataplane-mode=none`.
- `restrict-pod-policy-callers` and `restrict-service-policy-callers`: see [Who May Reach a Pod](#who-may-reach-a-pod).

Known exceptions are in `helm-charts/kyverno-policy/templates/mesh-authorization-exception.yaml`. A new entry in
`peerAuthentication.exceptions` of `helm-charts/istio-base/values.yaml` also needs an entry there.
On a first install, Argo CD creates policies after Services and workloads. Kyverno denies those at first, and the
automatic retry admits them a few seconds later.

Generated workload checks intentionally skip ReplicaSet history; live Pods and desired-state controllers still
carry the pod-level opt-out validation without reporting old zero-replica rollout templates.

Some platform namespaces stay outside ambient when they do not need the ambient traffic path.
Non-ambient platform namespaces still rely on Kubernetes RBAC, service-specific TLS where applicable, and Flannel `wireguard-native` for inter-node transport protection.

## Security Model

- mesh policy defaults to `STRICT`
- ambient TCP traffic uses Istio mTLS over HBONE
- north-south TCP and HTTP traffic from `gateway` to ambient backends uses the same mesh path
- inter-node pod traffic also uses Flannel `wireguard-native`

Temporary `PERMISSIVE` carveouts remain for known non-mesh callers:

- `gateway/gateway`
- `cert-manager/cert-manager-webhook`
- `external-secrets/external-secrets-webhook`
- `kyverno/kyverno-admission-controller`
- `kyverno/kyverno-cleanup-controller`
- `default/amazon-eks-pod-identity-webhook`
- `metallb-system/metallb-webhook`
- `cnpg-system/cloudnative-pg-webhook`, port `9443` only
- `vpa/vpa-webhook`, port `8000` only
- `<cluster>-status` in `hydra` and `teslamate`, port `8000` only

Not protected by Istio mTLS:

- `blocky` DNS on `53/UDP`
- Home Assistant CoAP on `5683/UDP`
- in-cluster DNS queries to `kube-system/coredns`
  - usually `UDP/53`
  - sometimes `TCP/53` fallback

These are also the main cases that can still be plaintext in transit. The
remaining non-ambient infrastructure paths are outside ambient mTLS, but
inter-node traffic there is still covered by Flannel `wireguard-native`.

For DNS clients that need an encrypted client-to-cluster path, Blocky also
serves a DoH endpoint over the internal HTTPS ingress path. Plain DNS on
`53/TCP` and `53/UDP` still remains available for clients that do not use DoH.

### Mitigations

- inter-node DNS traffic is still encrypted on the wire by Flannel `wireguard-native`
- the remaining exposure is mainly same-node DNS and UDP traffic
- if that becomes in-scope, the next controls are node hardening, pod placement constraints, and protocol-level encryption where available
- for DNS specifically, reducing direct pod-to-CoreDNS exposure would require a different DNS architecture rather than an Istio change

## Tailscale access

The `gateway-vip` connector is the tailnet exit node. It advertises only the
JetKVM, API VIP, gateway VIP, and six node addresses as `/32` routes. The
policy approves the routes and the exit node automatically. OpenTofu manages
the tailnet policy file, DNS, and device tags, routes, key expiry and
authorisation from `infrastructure/cloud/tailscale`. The policy file is
`policy.hujson` in that directory. Edit it there, not in the admin console, and
review the plan before applying. The device list (node IDs, hostnames and
routes) comes from the private `tfconfig`. See [Secrets](secrets.md).

To add an address, such as a new node:

1. Add its `/32` to both gateway devices in `tfconfig`, and its grants to
  `policy.hujson`. Apply the unit.
2. Add the `/32` to `advertiseRoutes` in `helm-charts/tailscale-operator`.

Keep `tfconfig` and `advertiseRoutes` the same. An apply disables any route that
`tfconfig` omits.

Keep the allow-all grant commented out. `autogroup:internet` covers public
addresses. Each advertised address needs its own grant.

User devices in `autogroup:member` can use the exit node. They can use TCP
`443` on the API VIP `192.168.10.50/32`, TCP `22` and `1024` on the nodes, and
TCP `80`, TCP `443` and all UDP ports on the JetKVM `192.168.10.41/32`. They
can also use these ports on the gateway VIP `192.168.10.51/32`:

- `443` for HTTPS
- `53` for DNS on TCP and UDP
- `5683` for Home Assistant CoAP on UDP

A tagged client receives only the ports named in its own grant. A tag replaces
the user identity. Grants for `autogroup:member` do not cover that device.

Leave key expiry enabled on phones. Disable key expiry on unattended tagged
machines.

Proxy pods drop forwarded traffic to private ranges other than the advertised
routes. Reply traffic to tailnet addresses stays open.

Exit-node pods keep cluster DNS. A VIP-only resolver cannot answer
`kubernetes.default.svc`, and the proxies then fail to load their state.

The proxies ServiceAccount may read and update only its own state Secrets.

When a new Gateway listener is added, add its port to the `autogroup:member`
VIP grant. A tailnet client cannot reach a listener that the grant omits.

## North-South Connectivity

Traffic entering the cluster follows this path:

1. for routed clients, the UniFi gateway evaluates the source-zone firewall policy
2. the client reaches the Envoy Gateway load balancer at `192.168.10.51`
3. the Envoy Gateway proxy in `gateway` matches a `Gateway` listener and `HTTPRoute`
4. the gateway sends to the destination Service, so ingress passes through the shared waypoint unless the Service stays off it
5. the destination node `ztunnel` forwards traffic to the target pod

This applies to TCP and HTTP traffic. UDP listeners can stay on Envoy Gateway,
but they do not gain Istio mTLS.

The UniFi exceptions and VLAN-specific access expectations are documented in
[Infrastructure operations](infrastructure.md#current-unifi-access-policy).

The Envoy proxy pods also set `ambient.istio.io/dns-capture=false` so ambient
DNS capture does not intercept Envoy's outbound connections to Blocky on
port 53.

### North-South Path

```mermaid
flowchart LR
  U["Client"] --> UF["UniFi Zone Firewall"]
  UF --> EG["Envoy Gateway Proxy\nNamespace=gateway\nGateway=gateway\nVIP=192.168.10.51"]
  EG --> W["Shared Waypoint\nNamespace=istio-waypoints\nGateway=waypoint\nHBONE 15008"]
  W --> ZD["Destination ztunnel"]
  ZD --> P["Application Pod"]
```

### Constraint

The controller and proxy need different ambient treatment:

- `envoy-gateway-system` stays `istio.io/dataplane-mode=none`
- `gateway` is ambient-enrolled so TCP and HTTP traffic from the ingress proxy can use the mesh path to backends

### JWT on HTTPRoutes

Sensitive routes attach an Envoy Gateway `SecurityPolicy` that validates a
Hydra JWT at the edge. The gateway sends to the Service, so gateway traffic
passes the waypoint, which checks the caller, port and path.

Browserless, searxng and the Kubernetes, UniFi and Proton MCP servers also
check the token at the waypoint. Each of these Services has a
`RequestAuthentication` with `targetRefs`, and its `AuthorizationPolicy` names
the required claims. The token routes of inference, Longhorn, Grafana,
Prometheus and Loki check the token at the gateway only.

The waypoint ignores a mesh-wide object without `targetRefs`. Kyverno
`require-security-policy` enforces a SecurityPolicy on new HTTPRoutes. MCP
edge and client flow: [MCP authentication](mcp-auth.md).

### Who May Reach a Pod

Unless an exception exists, a pod policy names only the waypoint, and Prometheus
on a metrics port. So the gateway cannot reach the pod directly, and its
requests pass the Service policy at the waypoint. Two Kyverno rules refuse a
policy that breaks this: `restrict-pod-policy-callers` and
`restrict-service-policy-callers`. The exceptions, for example Blocky DNS and
the databases, are in
`helm-charts/kyverno-policy/templates/mesh-callers-exception.yaml`.

One of these exceptions is temporary. The Home Assistant pod still accepts the
gateway directly, although its normal traffic already passes the waypoint. The
exception matches the exact current policy, so any other change to that policy
is refused. To remove it, first remove the gateway from the pod policy, then
remove the exception.

## East-West Connectivity

For ambient-enrolled services, the path is:

1. the source workload sends traffic normally
2. source node `ztunnel` captures it
3. `ztunnel` looks at the destination service and sends traffic to the waypoint assigned to that destination
4. traffic is forwarded over HBONE to the shared waypoint
5. the waypoint applies service-level L7 handling
6. traffic is forwarded toward the destination workload

### East-West Path

```mermaid
flowchart LR
  subgraph N1["Source Namespace (ambient)"]
    A["Source Pod"]
  end

  subgraph Z1["Source Node"]
    ZS["ztunnel"]
  end

  subgraph G["istio-waypoints"]
    W["Shared Waypoint\nGateway=waypoint\nService=waypoint:15008"]
  end

  subgraph Z2["Destination Node"]
    ZD["ztunnel"]
  end

  subgraph N2["Destination Namespace (ambient)"]
    B["Destination Pod"]
  end

  A --> ZS
  ZS -->|"HBONE / mTLS"| W
  W -->|"service-level L7 handling"| ZD
  ZD --> B
```

### Waypoint Selection

Waypoint selection is destination-driven.

- enrolled namespaces use `istio.io/use-waypoint`
- cross-namespace waypoint use is pointed at `istio.io/use-waypoint-namespace`
- source `ztunnel` sends traffic to the waypoint assigned to the destination service or namespace

With the current shared design, most ambient services point to the single
`waypoint` in `istio-waypoints`.

### Cross-Node Example

If a source pod runs on node1, the destination pod runs on node2, and the
shared waypoint pod selected for that service runs on node3, the path is:

1. node1 `ztunnel`
2. shared waypoint on node3
3. node2 `ztunnel`
4. destination pod

That means traffic can hairpin through the shared waypoint node instead of going directly from source node to destination node.

### What This Means

- L4 transport and mTLS come from `ztunnel`
- L7 policy and HTTP/gRPC telemetry come from the shared waypoint
- east-west traffic does not use sidecars
- the shared waypoint is the main L7 choke point for enrolled services
- shared waypoints reduce per-namespace proxy cost, but can add an extra cross-node hop

## Non-Ambient Connectivity

Workloads outside ambient do not use the ambient service path.

```mermaid
flowchart LR
  A["Source Pod"] --> B["Kubernetes networking"]
  B --> C["Destination Pod or Service"]
```

Current examples:

- `envoy-gateway-system`
- `istio-system`
- `istio-waypoints`
- `kube-system`
- `longhorn-system`
- UDP ingress paths such as `blocky` DNS and Home Assistant CoAP

### NetworkPolicy enforcement

The K3s kube-router controller enforces NetworkPolicy on traffic it evaluates, including direct traffic from pods
outside the mesh. Flannel still encrypts inter-node pod traffic. For mesh-captured egress, `ztunnel` starts the onward
connection from the node, so the controller does not evaluate the source pod's egress policy. The destination waypoint
enforces its AuthorizationPolicy for traffic routed through it.

For Phase B, test from inside the pods after all K3s servers use the same NetworkPolicy setting.

1. Start with Browserless. Repeat the pod, node and LAN address probes against known reachable targets, then probe a
  waypoint-bound Service with a caller the policy denies. Record which path handled each connection. Expect the
  waypoint to deny the unauthorised request. A direct IP probe that succeeds is still a gap if the traffic bypasses the
  waypoint and kube-router.
2. From a pod outside ambient with a policy that denies egress to the test targets, repeat the pod, node and LAN probes.
  Expect denial where the controller evaluates the traffic. Include an allowed probe to a known reachable target so a
  dead service cannot pass the denial test.
3. Make sure that DNS and required application paths still work. If a required path fails, stop the rollout. If you
  disable the controller again, follow the [K3s rule cleanup
  procedure](https://docs.k3s.io/networking/networking-services#network-policy-controller) because the existing rules
  persist.

## Operational Consequences

- enrolled services get ambient L4 transport through `ztunnel`
- enrolled services get L7 visibility through the shared waypoint
- the shared waypoint reduces resource usage compared with one waypoint per namespace
- the tradeoff is a shared L7 blast radius across many namespaces
