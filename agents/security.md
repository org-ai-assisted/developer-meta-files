# Security model (AI-Assisted)

## Introduction

Three threat models cover code in this org. A and B have **different
trust roots and different goals** for REMOTE bytes, so a property that
holds for one does not hold for the other; they are mutually exclusive
per codepath. C is an ORTHOGONAL local-privilege / confinement axis
that can apply on top of either. This file documents all three; the
production-code model (B) has a fuller deep dive in derivative-maker.

The split exists because:

- **CI workflows** run on github.com
  github.com is the trust root
  because github.com is the action target. There is no way to
  run CI actions while distrusting github.com.
- **release artifacts**
  The release's integrity must be independent of github.com.
  github.com is a transport, not a trust root; only Sequoia (`sq`)
  digital software signatures over upstream tags count.

The rest of this file develops the three threat models, then lists the
shared code conventions (untrusted-input handling, things we don't
carry in-tree).

## Threat model A: CI workflows

**Scope:**

- `.github/workflows/*.yml` + their `ci/*.sh` runners - run **only**
  in GitHub Actions, never from a maintainer machine.

(Maintainers do not run CI scripts locally.)

**Trusted (out of scope):**

- **github.com itself.** Malicious code shipped through github.com,
  compromised git serving infrastructure, force-pushes / roll-back
  attacks on public repos we depend on (`Kicksecure/helper-scripts`,
  `Kicksecure/genmkfile`). We pin to a branch (`master`), not a
  commit SHA. Adding workflow vars and SHA-pin ceremony around
  every helper-scripts pull would be heavy ceremony for a threat
  we do not model. CI runs on github.com; if github.com is
  compromised, the CI itself is compromised.

- **`PATH`.** `command -v <helper>` is a first-hit lookup against
  the operator's `PATH`. If `PATH` has been hijacked to shadow
  these binaries, the script cannot recover; PATH integrity is an
  operator responsibility.

- **Authentication tokens.** Tokens are treated as a *secret to
  protect* (xtrace suppression, no argv leak via curl `--config`)
  but their content is *trusted as authentic*. A short cheap
  format check (length cap, `^[A-Za-z0-9_]+$`) so a token file
  accidentally containing a comment or trailing quote fails closed
  instead of corrupting downstream config; we do **not** treat the
  token as hostile data.

- **The CI's local filesystem.** `/tmp`, `${HOME}/.config`,
  the source tree itself. If an attacker can write to those, they
  can already run arbitrary code as the operator and the script
  cannot defend.

**Untrusted (in scope):**

API response bytes from github.com (the JSON we parse) are treated
as hostile data. See "Code conventions" below.

## Threat model B: production code

**Scope:** the build that produces release artifacts.

**Trusted:** Sequoia (`sq`) signatures over upstream Git tags.
The maintainer's local filesystem at the moment `derivative-update`
runs (i.e. the operator is expected to have verified repo integrity
out-of-band before invoking).

**Untrusted:** everything pulled from github.com. `git checkout`
does NOT execute against a fetched ref until that ref has been
cryptographically verified by `help-steps/git_sanity_test`. github.com
and the git transport are *explicitly distrusted*; only the signed
tag is trusted.

This file does not enumerate the production-code rules; for that
side, see:

* [`derivative-maker/agents/security.md`](https://github.com/Kicksecure/derivative-maker/blob/master/agents/security.md)
* [`derivative-maker/agents/git_sanity_test_security.md`](https://github.com/Kicksecure/derivative-maker/blob/master/agents/git_sanity_test_security.md).

## Threat model C: local privilege / confinement boundary

Orthogonal to A/B (which fix the trust root for REMOTE bytes). C governs a
LOCAL attacker and applies to any code -- CI tooling, production build, or
sandboxed tooling -- running with a privilege or confinement boundary between
principals. Its purpose is to STOP the treadmill of hardening against
unrealistic same-principal "attacks."

**Principal** = the (account, confinement-domain) pair. A bubblewrap- or
AppArmor-confined process (or one dropped to a restricted account) is a
DIFFERENT principal from an unconfined one at the same UID -- it holds reduced
rights, so a channel between them crosses a boundary.

**The criterion (decides in/out of scope):**

- **Same principal, full rights -> OUT of scope.** An env var, symlink, or file
  race performed AS the account the code runs as AND within its confinement
  domain, holding full rights, is not a threat: that principal already has code
  execution, so there is nothing to protect. An app resisting a "fully-malicious
  env" set by its own user protects nothing -- that is the treadmill. (Stated
  for the filesystem under Threat model A; it generalizes.)
- **Gaining a principal/capability you do NOT hold -> IN scope.** The same
  technique is real when abusing it yields what the attacker lacked:
  - **vertical** -- unprivileged -> root (classic LPE);
  - **lateral** -- one non-root account -> another (e.g. `user` -> `sdwdate`);
  - **confinement escape** -- out of an AppArmor profile, a bubblewrap
    namespace, or a privilege-dropped account (TB-Updater-style). A confined
    process holds REDUCED rights, so breaking out grants capability.

**Env vars / PATH.** Trust the env only at a crossing you have CONFIRMED scrubs
the variable you rely on, and note that scrubbing strength DIFFERS: bubblewrap
`--clearenv` clears everything, `setpriv --reset-env` resets to a small set but
PRESERVES `TERM`, and an env-scrubbing AppArmor exec mode (capital
`Px`/`Cx`/`Ux`, NOT lowercase `px`/`cx`/`ux` or inherit `ix`) applies only glibc
secure-execution -- it drops the unsafe set (`LD_*` etc.) but leaves `TERM`,
`PATH` and arbitrary caller vars intact. Only a full clear (`--clearenv`) makes
the confined/dropped principal's env trusted by construction; under a PARTIAL
scrub, even where policy rides argv, check WHICH vars survive and how their
consumers use them -- do not treat the crossing as fully trusted. A variable
added back after a clear (`--setenv`) is only as trusted as its source. Where it does
NOT scrub, the surviving env is lower-principal-controlled and IN scope -- but
the two elevations differ. `sudo` RESETS the env (`env_reset`),
but a compiled-in, sudoers-configurable allow-list still crosses -- BROADER than
the obvious locale/display vars and including caller-controlled values such as
`PS1` (a crafted `PS1` reaches an interactive root shell); per-rule
`Defaults`/`SETENV` can widen it further. The exact kept set, and whether a kept
value is sanitized, are sudo-version- and config-specific -- do NOT assume them;
treat every surviving var as lower-principal-controlled and IN scope, and confirm
the kept set against sudo's own docs plus the live configuration. `SUDO_USER`/`SUDO_UID`/`SUDO_GID` are SET from
the real invoking identity -- so validate those survivors and never trust
`SUDO_USER` as authorization (the `trust-sudo-user` class), but do NOT assume the
caller's general env passed through. It crosses intact only where NOTHING
scrubbed it -- a wrapper/exec that skips `setpriv --reset-env` with no
secure-execution -- and there `BASH_ENV`/`ENV`/`LD_*` survive and are in scope
(the `path-hijack` class). A setuid / AT_SECURE binary is NOT that case: glibc
secure-execution drops the unsafe set (`LD_*`) and bash in privileged mode
ignores `BASH_ENV`/`ENV` (other caller vars still cross -- check them). systemd
is a different source: in a unit file `Environment=` is fixed and
`PassEnvironment=` imports from the service manager's env, neither from an
invoking caller. A transient unit takes both from its creator
(`systemd-run --setenv`), so check who may create it. Tool lookup is
bare-name against a trusted same-principal PATH; PATH integrity within one
principal is an operator responsibility (see Threat model A).

**Symlinks.** A same-principal symlink is out of scope. A symlink planted by a
principal the FOLLOWING side does not fully trust -- a lower principal (vertical
LPE), a peer account (lateral), or a confined one -- is in scope: refuse it.
`O_NOFOLLOW` guards only the leaf, so walk the path component-wise; a privileged
or cross-account `mkdir --parents` follows a planted PARENT, so create-as-owner
(e.g. `runuser`) instead.

**Shared files / IPC (socket, FIFO, status file, EnvironmentFile).** A channel
is in scope when one end is a principal the other does not fully trust -- across
a user account OR a confinement boundary, INCLUDING a confined writer feeding a
full-rights reader at the SAME UID (a confinement escape). Validate on the
trusting (reading) side: parser + authorizer + charset. Only a channel whose
both ends are the same principal (same account, same confinement domain, full
rights) is out of scope.

**TOCTOU / races.** In scope only when the race crosses a principal (e.g. a
lower account swapping a file staged for a root install). An acceptance must
cite a real mitigation (a trusted window, a root-only staging dir), never "no
adversary." Atomic create (`install -d -m`, `mkdir --mode=`) closes the
permission-window class (bash-style-guide R-172/R-173).

**Exploitability is a human verdict, not a tool claim.** The `dm-root-lpe-audit`
/ `lpe_sinks.py` scanner EMITS candidates by category (`symlink-follow`,
`untrusted-source-eval` HIGH; `home-recursive-write`, `trust-sudo-user`,
`tmp-race`, `world-writable-perms`, `path-hijack` MEDIUM; `root-write-user-path`
LOW); reachability is a per-candidate review call.

Setuid / `NoNewPrivileges` interactions:
see [`systemd-wx-hardening.md`](systemd-wx-hardening.md).

## Comparison at a glance

| Property | A: CI / maintenance tooling | B: production code |
|---|---|---|
| Where it runs | GitHub Actions (workflows) | maintainer machine (build) |
| Goal | CI testing | produce signed release artifacts |
| Trust root | github.com (the action target) | Sequoia (`sq`) signed tags |
| github.com | trusted | NOT trusted (transport only) |
| git transport | trusted | NOT trusted |
| Branch vs SHA pin | branch (`master`) is fine | n/a (signed tag, not branch) |
| Untrusted bytes | remote servers | upstream git refs (until verified), remote servers |
| Verification before checkout | optional | required |
| Local filesystem | trusted | trusted (verified out-of-band) |
| `PATH` | trusted | trusted |

## API-derived strings are untrusted

Treat every byte returned by an external service as untrusted. Two
enforcement points:

1. **Identifier sinks** - URL paths, file paths, command-line
   arguments, git arguments. Pass through a strict allowlist
   validator (e.g. `^[A-Za-z0-9._-]+$` for names, `^[0-9]+$` with
   a length cap for numeric IDs) before use.

2. **Display sinks** - anything that flows into a `printf` for an
   operator-visible message. Pass through a sanitizer (e.g.
   `sanitize-string` from helper-scripts) that strips ANSI escapes,
   control characters, HTML markup, and truncates oversized
   payloads.

Bound the local damage a hostile or misbehaving server can cause
through pagination, redirect chains, or oversized bodies via
per-tool caps (max pages, max redirects, max body size, max ID
length).

## Parser-level trust assumptions

The "API bytes are untrusted" rule above governs the LOGIC of how
parsed values are used. It does NOT mitigate memory-safety bugs in
the parser ITSELF. Every script in this org makes implicit trust
assumptions about its parsing tools:

- **`jq`** (C). Trusted to parse hostile JSON without overflowing.
- **`curl`** (C). Trusted to handle hostile HTTP responses.
- **bash**

## Destructive ops gate on host state, not payload shape

When an operation over an untrusted transport decides whether to
DESTROY existing host data (wipe-then-replace, `safe-rm` + `mv`,
overwrite), gate that decision on the HOST's own state, never on any
property of the incoming payload. The untrusted side controls the
payload SHAPE -- an archive/stream can be a file where a dir is
expected, empty, or a misnamed top-level -- so `if <payload is a dir>
then preserve else wipe` is attacker-controlled: force the payload
non-dir and the wipe branch fires on the host.

- Key the destructive branch on the host dest (does it already hold a
  dir / `.git`?), not on the staged payload. On host-present-and-
  payload-malformed, refuse / die -- never fall through to a wipe.
- `[ -d X ]` FOLLOWS symlinks: a symlink-to-dir passes a bare `-d`
  gate, then an `rsync SRC/ DST/` trailing-slash source dereferences it
  and copies the link target. Consider the security impact of symlinks
  on a case-by-case basis and consider if they should be rejected.
- Test the hostile shapes explicitly -- file-named-as-dir, empty,
  misnamed top-level, symlink-to-dir -- asserting the host artifact
  SURVIVES and nothing exfiltrates. Exercise the REPLACE-OVER-EXISTING
  path, not only the fresh / empty-dest path, which hides data-loss
  bugs.

## What we do not carry in the source tree

- **Speculative / aspirational security findings** ("if X ever
  publishes a stable Y, we could call it"). Belongs in a follow-up
  issue, not a TODO comment with a sample body block.
- **CI tests proving a one-line fix works.** Code review catches
  "missing value for --include exits 64"; a dedicated
  `test_missing_option_value_rejected.sh` does not pay for itself.
- **Tests that mock binaries via shell function override** (e.g.
  `stat() { return 1; }` to fake a stat failure). They are fragile
  (defeated by `command stat` or absolute-path invocations), and
  prove only that the mock fires, not that real-binary failure is
  handled. Fix the underlying production code path so it fails
  closed; rely on review to confirm.

## Conclusion

Don't copy assumptions from one model into the other - especially:
never add SHA-pin ceremony to threat-model-A code on the basis that
"production code does it"; never accept a branch pin in
threat-model-B code on the basis that "CI tooling does it." The
trust roots are different, so the right answer is different.

In doubt, ask.
