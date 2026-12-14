#!/bin/sh
# First install: set token= in secrets/cloudflared.env, then run
#   sh deploy.sh secrets
#   sh deploy.sh
# On subsequent deployments run just `sh deploy.sh` unless credentials changed.
set -eu

usage() {
    echo "Usage: sh deploy.sh [deploy|secrets]"
    echo "  deploy   Install or update workloads in pcar and wait for readiness (default)."
    echo "  secrets  Apply secrets/cloudflared.env and optional secrets/grafana.env."
    echo "           Reload existing deployments whose credentials changed."
}

if [ "$#" -gt 1 ]; then
    usage >&2
    exit 2
fi
case ${1:-deploy} in
    deploy|secrets) ;;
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
    deployment=$(pcar get "deployment/$1" --ignore-not-found -o name)
    [ -n "$deployment" ] || return 0
    pcar rollout restart "$deployment"
    pcar rollout status "$deployment" --timeout=10m
}

if [ "${1:-deploy}" = secrets ]; then
    require_setting secrets/cloudflared.env token
    if [ -f secrets/grafana.env ]; then
        require_setting secrets/grafana.env grafana-secret-key
    fi

    previous=$(secret_version pcar-cloudflared)
    pcar apply --server-side -k secrets
    reload_if_changed pcar-cloudflared "$previous"

    if [ -f secrets/grafana.env ]; then
        previous=$(secret_version pcar-monitoring)
        pcar create secret generic pcar-monitoring --from-env-file=secrets/grafana.env \
            --dry-run=client -o yaml | pcar apply --server-side -f -
        reload_if_changed pcar-monitoring "$previous"
    fi
    exit 0
fi

# The pod can mount the existing claim even when the deployer cannot read PVCs.
pcar apply --dry-run=server -k .
pcar apply -k .
pcar rollout status deployment/pcar-monitoring --timeout=10m
pcar rollout status deployment/pcar-cloudflared --timeout=5m
pcar get pods,svc -l app.kubernetes.io/part-of=pcar
