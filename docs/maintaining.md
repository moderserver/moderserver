# Maintaining ModerServer

## Updating a platform component

The charts in `platform/components` are written by hand from what upstream
deploys, so a new version can need more than a new image.

1. Set `appVersion` in the component's `Chart.yaml`, or run `make update-all`.
2. Run `make verify-all`.
   - CRDs changed: run `hack/update-crds.sh`.
   - Upstream deploys something else: the check prints the difference between
     the old and the new upstream manifest.
3. For each difference: port it to the templates, or ignore it if it concerns
   something the component leaves out on purpose.
4. Run `hack/update-upstream.sh` and commit the `upstream.lock` it writes.
5. Say in the commit message what was ported and what was ignored.
6. Run `make test-e2e`.

Upstream sources are listed in `hack/lib/upstream.sh` and `hack/lib/crds.sh`.
