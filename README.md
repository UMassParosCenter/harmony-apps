# harmony-apps
Apps for the harmony cluster @ UMass Amherst

## PCAR

Grafana and InfluxDB each run one pod using separate directories on `pcar-pvc`
in namespace `pcar`. The claim must support `ReadWriteMany` (RWX) for the pods
to run on different nodes. Both Deployments use `Recreate` for single-writer
updates.

### Switching from the shared pod

1. Confirm RWX with the storage provider and back up the databases.
2. In Grafana, edit the existing InfluxDB data source. Set its URL to
   `http://pcar-influxdb:8086` instead of `localhost` or `127.0.0.1`.
   The Cloudflare routes use the same Service names as before.
3. Run `./deploy.sh migrate` once. It validates the new manifests, removes
   the old `pcar-monitoring` Deployment and waits for its pod to terminate
   before starting the two new Deployments. Expect a brief outage. The PVC,
   database directories and existing Secrets stay in place.
4. In Grafana, use **Save & test** on the data source.

For routine updates, run `./deploy.sh`. For a new installation, set the tunnel
token in `secrets/cloudflared.env` using the example, run `./deploy.sh secrets`,
then `./deploy.sh`. Run the secrets command again when credentials change.
