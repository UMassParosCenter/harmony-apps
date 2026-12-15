#!/bin/sh
# First install: fill in secrets/cloudflared.env and secrets/tailscale.env, then run
#   sh deploy.sh secrets
#   sh deploy.sh
# Existing shared pod: use `sh deploy.sh migrate` once before normal updates.
# On subsequent deployments run just `sh deploy.sh` unless credentials changed.
set -eu

usage() {
    echo "Usage: sh deploy.sh [deploy|migrate|secrets]"
    echo "  deploy   Install or update workloads in pcar and wait for readiness (default)."
    echo "  migrate  Replace the old pcar-monitoring Deployment with separate pods."
    echo "           Requires RWX storage; briefly stops Grafana and InfluxDB."
    echo "  secrets  Apply Cloudflare, Tailscale and optional Grafana credentials."
    echo "           Tailscale uses its persisted identity after enrollment."
}

if [ "$#" -gt 1 ]; then
    usage >&2
    exit 2
fi
action=${1:-deploy}
case $action in
    deploy|migrate|secrets) ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
esac

unset CDPATH
cd "$(dirname "$0")"

pcar() {
    kubectl -n pcar "$@"
}

require_setting() {
    if ! grep -Eq "^$2=[^[:space:]]+" "$1" || grep -Eq "^$2=(REPLACE_WITH_|YOUR_EXISTING_KEY)" "$1"; then
        echo "Set $2 in $1 before applying secrets." >&2
        exit 1
    fi
}

secret_version() {
    pcar get "secret/$1" --ignore-not-found -o jsonpath='{.metadata.resourceVersion}'
}

# Secret values injected as environment variables change only when a pod starts.
reload_if_changed() {
    current=$(secret_version "$1")
    [ "$current" != "$2" ] || return 0
    deployment=$(pcar get "deployment/$3" --ignore-not-found -o name)
    [ -n "$deployment" ] || return 0
    pcar rollout restart "$deployment"
    pcar rollout status "$deployment" --timeout=10m
}

if [ "$action" = secrets ]; then
    require_setting secrets/cloudflared.env token
    require_setting secrets/tailscale.env authkey
    if [ -f secrets/grafana.env ]; then
        require_setting secrets/grafana.env grafana-secret-key
    fi

    previous=$(secret_version pcar-cloudflared)
    pcar apply --server-side -k secrets
    reload_if_changed pcar-cloudflared "$previous" pcar-cloudflared

    if [ -f secrets/grafana.env ]; then
        previous=$(secret_version pcar-monitoring)
        pcar create secret generic pcar-monitoring --from-env-file=secrets/grafana.env \
            --dry-run=client -o yaml | pcar apply --server-side -f -
        # Keep the original Secret name so existing Grafana data still decrypts.
        reload_if_changed pcar-monitoring "$previous" pcar-grafana
    fi
    exit 0
fi

# Validate the replacement before interrupting the running databases.
pcar apply --dry-run=server -k .
tailscale_secret=$(secret_version pcar-tailscale)
if [ -z "$tailscale_secret" ]; then
    echo "Missing pcar-tailscale. Configure secrets/tailscale.env and run: sh deploy.sh secrets" >&2
    exit 1
fi
legacy=$(pcar get deployment/pcar-monitoring --ignore-not-found -o name)
if [ -n "$legacy" ]; then
    if [ "$action" != migrate ]; then
        echo "Shared deployment detected. Confirm pcar-pvc is RWX, then run: sh deploy.sh migrate" >&2
        exit 1
    fi
    # Foreground deletion waits for the old writers. The PVC is independently owned.
    pcar delete deployment/pcar-monitoring --cascade=foreground --wait=true --timeout=5m
fi

# Also guard against a previous interrupted migration with a terminating pod.
old_pods=$(pcar get pods -l app.kubernetes.io/name=pcar-monitoring -o name)
if [ -n "$old_pods" ]; then
    echo "Old monitoring pods are still present. Wait for them to terminate and rerun." >&2
    exit 1
fi

portal_generation=$(pcar get deployment/pcar-webportal --ignore-not-found -o jsonpath='{.metadata.generation}')
pcar apply -k .

# An unchanged "latest" template needs a new pod to fetch the current main.
# A new or changed Deployment already starts its own rollout.
portal_state=$(pcar get deployment/pcar-webportal \
    -o jsonpath='{.metadata.generation}:{.spec.template.spec.initContainers[*].env[?(@.name=="PORTAL_REF")].value}')
if [ "$portal_state" = "$portal_generation:latest" ]; then
    pcar rollout restart deployment/pcar-webportal
fi

pcar rollout status deployment/pcar-influxdb --timeout=10m
pcar rollout status deployment/pcar-grafana --timeout=10m
pcar rollout status deployment/pcar-webportal --timeout=5m
pcar rollout status deployment/pcar-cloudflared --timeout=5m
pcar rollout status deployment/pcar-tailscale --timeout=5m
pcar get pods,svc -l app.kubernetes.io/part-of=pcar
