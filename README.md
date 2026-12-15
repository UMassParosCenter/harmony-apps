# harmony-apps
Apps for the harmony cluster @ UMass Amherst

## Web portal

Set `PORTAL_REF` in [webportal/deployment.yaml](webportal/deployment.yaml) to a
quoted [pcarWebPortal](https://github.com/UMassParosCenter/pcarWebPortal) tag
(initially `"0.1.0"`), a commit SHA, or `"latest"` for the tip of `main`.
Run `sh deploy.sh` to apply the selection. With `latest`, running the script
again refreshes the portal even when the manifest hasn't changed.

Each new pod downloads the selected archive from `codeload.github.com` over
HTTPS. Apache serves the checkout's `webroot/` with PHP. The previous pod
keeps serving until the replacement passes its HTTP readiness check.

In the existing Cloudflare Tunnel's **Published application routes**, point
the public hostname at **HTTP** `pcar-webportal:80` (full URL:
`http://pcar-webportal:80`). The tunnel and Service share the `pcar` namespace.
