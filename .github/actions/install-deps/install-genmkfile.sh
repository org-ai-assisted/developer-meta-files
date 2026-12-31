#!/bin/bash

## Copyright (C) 2026 - 2026 ENCRYPTED SUPPORT LLC <adrelanos@whonix.org>
## See the file COPYING for copying conditions.

## AI-Assisted

## CI helper: install genmkfile from its upstream git repository
## into the system. genmkfile then becomes available on PATH so
## subsequent CI steps can use `genmkfile install` to install
## helper-scripts and the caller repo itself.
##
## Context-aware sudo: works both in a root container
## (debian:trixie etc., no sudo wrapper) and on a non-root host
## runner (ubuntu-latest, sudo NOPASSWD).
##
## Org resolution: defaults to Kicksecure (the canonical upstream).
## Override with GENMKFILE_OWNER env var when running from a
## mirror org (e.g. org-ai-assisted) that hosts its own fork.

set -o errexit
set -o nounset
set -o pipefail
set -o errtrace
shopt -s inherit_errexit
shopt -s shift_verbose
export LC_ALL=C

if [ "${CI:-}" != "true" ]; then
   printf '%s\n' \
      'error: this script must run with CI=true (GitHub Actions or equivalent).' >&2
   exit 1
fi

## Trailing '--' in the array terminates sudo's option parsing -
## defense in depth so a future prepended argument cannot smuggle
## a sudo flag.
sudo_prefix=()
if [ "$(id -u)" -ne 0 ]; then
   sudo_prefix=(sudo --non-interactive --)
fi

readonly sudo_prefix
clone_dir="$(mktemp --directory)"
readonly clone_dir
readonly upstream_owner="${GENMKFILE_OWNER:-Kicksecure}"
readonly upstream_url="https://github.com/${upstream_owner}/genmkfile.git"

## org-ai-assisted develops on 'ai'; the upstream orgs have no such branch.
upstream_branch='master'
if [ "${upstream_owner}" = 'org-ai-assisted' ]; then
   upstream_branch='ai'
fi
readonly upstream_branch

git clone --depth=1 --no-tags --branch="${upstream_branch}" -- "${upstream_url}" "${clone_dir}"
cd -- "${clone_dir}"
## genmkfile deb-all-dep-echo parses debian/control with grep-dctrl (dctrl-tools) and
## cleans up with safe-rm, so both must exist BEFORE it runs. Install them here rather
## than relying on every caller to add them to apt-packages. DEBIAN_FRONTEND rides the privileged
## command via env: sudo's env_reset drops a plain export before apt-get runs.
"${sudo_prefix[@]}" apt-get update
"${sudo_prefix[@]}" env DEBIAN_FRONTEND=noninteractive \
   apt-get install --yes --no-install-recommends -- dctrl-tools safe-rm
## Ubuntu 24.04 does not ship genmkfile's two SBOM libraries. Only a package build uses
## them, so leave them out where apt does not know them. Any other missing package fails.
dependency_text="$(./usr/bin/genmkfile deb-all-dep-echo)"
readonly dependency_text
dependency_list=()
while IFS= read -r dependency_item; do
   case "${dependency_item}" in
      python3-cyclonedx-lib|python3-packageurl)
         if ! apt-cache show -- "${dependency_item}" >/dev/null 2>&1; then
            printf '%s\n' "notice: '${dependency_item}' is not available, left out." >&2
            continue
         fi
         ;;
   esac
   dependency_list+=( "${dependency_item}" )
done <<< "${dependency_text}"
readonly dependency_list
"${sudo_prefix[@]}" env DEBIAN_FRONTEND=noninteractive \
   apt-get install --yes --no-install-recommends -- "${dependency_list[@]}"
"${sudo_prefix[@]}" ./usr/bin/genmkfile install
