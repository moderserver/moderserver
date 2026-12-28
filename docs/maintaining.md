# Maintaining ModerServer

## Updating dependencies

Every pinned version is tracked by Renovate (`.github/renovate.json`).

1. Run `hack/run-renovate.sh` to list the available updates.
2. Run `make update-all` to apply them, CRDs included.
3. Run `make verify-all`. If a platform component changed, follow the section
   below from step 2.
4. Delete `_output/images` (the installer reuses the images it finds there),
   then run `make build-all`, `make test-conformance` and `make test-e2e`.

The images install the Alpine security fixes available when they are built
(`apk upgrade`). Docker reuses its build cache, so when the scan reports an
Alpine package that has a fix, run `docker builder prune -af` first.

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

## Releasing a version

Change `version:` in `platform/system/Chart.yaml` and push the commit to
`main`. When every test has passed on it, CI publishes the images, then creates
the tag `vX.Y.Z` and the GitHub release holding the installer and its checksum.
A commit that does not change the version publishes nothing.

Servers follow the version tags: each one moves to the new version by itself.
