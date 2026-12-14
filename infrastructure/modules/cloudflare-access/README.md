# cloudflare-access

## Applications and bypass policies

Each bypass policy is a reusable account policy backed by one IP list. The
applications attach these policies by ID.

| Application        | Path                  | Bypass policies   |
|--------------------|-----------------------|-------------------|
| hostname-wide      | none                  | Cluster           |
| argocd-webhook     | `/argocd/api/webhook` | Cluster, GitHub   |
| jung2bot-prod      | `/jung2bot/prod`      | Cluster, Telegram |
| jung2bot-dev       | `/jung2bot/dev`       | Cluster, Telegram |
| httpbin-probe      | `/httpbin/status/200` | Cluster, WebGazer |
| jung2bot-prod-ping | `/jung2bot/prod/ping` | Cluster, WebGazer |
| jung2bot-dev-ping  | `/jung2bot/dev/ping`  | Cluster, WebGazer |

An application path also covers its subpaths. When several applications
cover a request, the application with the most specific path wins. That
application does not inherit the policies of a broader application, so
every path application lists the cluster policy again. See
[Access application paths](https://developers.cloudflare.com/cloudflare-one/access-controls/policies/app-paths/).

The hostname-wide application depends on the path applications. In one
apply, Terraform creates the path applications before it removes the
external bypasses from the hostname-wide application.

## Where to find the Telegram webhook IP ranges

[https://core.telegram.org/bots/webhooks](https://core.telegram.org/bots/webhooks)

## Where to find the WebGazer probe IP addresses

[https://api.webgazer.io/ip-addresses](https://api.webgazer.io/ip-addresses)
