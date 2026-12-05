#!/bin/bash

## Copyright (C) 2026 - 2026 ENCRYPTED SUPPORT LLC <adrelanos@whonix.org>
## See the file COPYING for copying conditions.

## AI-Assisted

## Decide which companion repo ref a CI job should check out, and emit it
## as `ref=` on $GITHUB_OUTPUT. dist-ai is the default companion.
##
## WHY THIS EXISTS: a companion pinned to a fixed branch cannot test a
## cross-repo change atomically. dist-ai holds the tests, the consumers hold
## the behaviour those tests assert, and helper-scripts / genmkfile hold
## libraries the consumer's code builds against. A consumer change that needs
## a matching companion change has no green path when the companion ref is
## fixed: the consumer runs against the companion's OLD state (red), and
## landing the companion half first breaks its CI against the consumer's
## unchanged side (also red).
##
## THE RULE (first match wins):
##   1. the companion IS the repo under test -> its own commit (it is the
##      subject there, not a dependency).
##   2. a companion branch with the SAME name as the branch under test ->
##      that branch, so both halves of a coordinated change travel under one
##      branch name and are tested together.
##   3. otherwise the companion's 'ai' branch -- this org's single live
##      integration line. 'master' is a lagging upstream mirror, so a
##      consumer's master (and any branch with no same-named companion) is
##      tested against the real integration line, not stale master.
##   4. 'master' as the final safety net, only when 'ai' is absent or the
##      probe fails.
##
## Read-only: a `git ls-remote` against a public repo, no token, no checkout.
## Unresolvable for ANY reason -> 'master', because the fallback must be the
## state of the world, never a hard failure of an unrelated job.

set -o errexit
set -o nounset
set -o pipefail
set -o errtrace
shopt -s inherit_errexit
shopt -s shift_verbose
export LC_ALL=C

me="${0##*/}"

## Expected env (all set by the calling action):
##   THIS_REPO      github.repository
##   THIS_SHA       github.sha
##   BRANCH_NAME    github.head_ref (PR) or github.ref_name (push)
##   COMPANION_REPO   owner/repo of the companion (default dist-ai)
[ -v THIS_REPO ] || THIS_REPO=''
[ -v THIS_SHA ] || THIS_SHA=''
[ -v BRANCH_NAME ] || BRANCH_NAME=''
[ -v COMPANION_REPO ] || COMPANION_REPO='org-ai-assisted/dist-ai'

## Remote to probe. Defaults to the public GitHub URL for COMPANION_REPO;
## override to point at a mirror, or at a local repository so a test can
## assert the resolution paths without depending on which branches happen to
## exist on github.com right now.
##
## That dependency is not hypothetical: the first version of the test probed
## a real repo for a real branch, and merging the PR that carried that branch
## auto-deleted it, so the test began reporting the fallback and failed. An
## assertion whose subject can be deleted by unrelated work is not an
## assertion.
[ -v COMPANION_REMOTE_URL ] || COMPANION_REMOTE_URL="https://github.com/${COMPANION_REPO}.git"

emit() {
   printf '%s\n' "${me}: companion ref -> $1 ($2)" >&2
   printf '%s\n' "ref=$1" >> "${GITHUB_OUTPUT}"
   exit 0
}

## Does refs/heads/<branch> exist in the companion? Returns 0 on a confirmed
## EXACT match, 1 otherwise -- including ANY probe error (a transient network
## failure, a missing git), which must fail OPEN to the caller's fallback and
## never redden this unrelated job.
##
## Each line of discipline below guards a real hole:
##   * ls-remote, not the REST API: no token, no rate limit, answers the
##     exact question without a checkout.
##   * No --heads/--branches: --branches (the modern --heads spelling) is
##     unknown to git < 2.46 and errors on old container images (debian
##     oldstable, ubuntu 22.04/24.04), where the error -- swallowed to the
##     fallback by design -- would silently defeat resolution. Without it the
##     <pattern> is NOT a scoped refspec: it tail-matches at any '/' boundary
##     across ALL namespaces, so a tag refs/tags/refs/heads/<b>, a nested
##     branch, or a glob metacharacter in <b> would false-positive. Require an
##     EXACT refs/heads/<b> output line, never a bare zero-exit probe.
##   * Pure-bash compare, not awk: awk is an EXTERNAL dependency absent on
##     Fedora 42+ base images and the installer-cli build lanes
##     ('awk: command not found' is 127, a nonzero pipe under pipefail, which
##     fails open and silently defeats resolution), and 'awk -v ref=' would
##     C-unescape a backslash in BRANCH_NAME into a DIFFERENT ref that
##     ls-remote returned and false-match. A byte-exact bash compare keeps the
##     raw name.
##   * Gate on ls-remote's EXIT STATUS, not partial stdout: git can print
##     matched refs and THEN exit nonzero on a mid-stream transport
##     disconnect, so trusting partial stdout would select a branch on a
##     FAILED probe. The 'if refs=$(...)' reads the status in a condition
##     (errexit does not kill the script on a probe failure) and iterates the
##     captured refs ONLY on success; a failure falls through, discarding the
##     partial stdout.
branch_exists_remote() {
   local probe_branch="$1"
   local want_ref="refs/heads/${probe_branch}"
   local refs _sha ref
   if refs="$(git ls-remote -- "${COMPANION_REMOTE_URL}" "refs/heads/${probe_branch}" 2>/dev/null)"; then
      while IFS=$'\t' read -r _sha ref; do
         if [ "${ref}" = "${want_ref}" ]; then
            return 0
         fi
      done <<< "${refs}"
   fi
   return 1
}

## 1. The companion is testing itself: its own commit is the subject.
if [ "${THIS_REPO}" = "${COMPANION_REPO}" ]; then
   emit "${THIS_SHA}" 'this IS the companion; testing its own commit'
fi

## 2. A usable, non-master branch name may carry a coordinated cross-repo
## change under a shared name -- prefer the companion's same-named branch.
## 'master', empty, and names git ls-remote cannot safely take as a pattern
## (whitespace, a leading dash) are NOT probed as-is; they fall through to the
## 'ai' integration line below.
case "${BRANCH_NAME}" in
   ''|'master'|*' '*|-*)
      true
      ;;
   *)
      if branch_exists_remote "${BRANCH_NAME}"; then
         emit "${BRANCH_NAME}" "same-named branch exists in ${COMPANION_REPO}"
      fi
      ;;
esac

## 3. The 'ai' integration line is this org's live state (master lags). Use it
## when it exists. The '!= ai' guard skips a redundant re-probe when the
## branch under test IS 'ai' and step 2 already found it absent.
if [ "${BRANCH_NAME}" != 'ai' ] && branch_exists_remote 'ai'; then
   emit 'ai' "companion 'ai' integration line (branch under test: '${BRANCH_NAME}')"
fi

## 4. Safety net: 'ai' absent or unprobeable -> 'master', never a hard fail.
emit 'master' "no 'ai' line in ${COMPANION_REPO}; using master"
