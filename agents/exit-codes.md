# Exit Codes (AI-Assisted)

Conventions and de-facto standards for process exit codes on Linux
(primarily Debian). There is no single mandatory standard; four sources
overlap. Pick the narrowest that fits, never colliding with the
shell-reserved values (see below), in this order of preference for our
scripts: plain `0`/`1` (and `2` for a usage error) as the baseline ->
`sysexits.h` (64..78) for richer CLI error categories -> LSB (2..7) for
services.

Hard rule for our scripts: `0` == success, any non-zero == failure.
Never invert it. Reserve a non-zero code for a distinct, documented
meaning; do not scatter bare `exit 1` where a caller must branch on the
reason.


## The 0..255 range and shell-reserved values

Exit status is one byte: `0..255`. `wait`/`$?` cannot carry more; `exit
256` wraps to `0`. Bash reserves the top of the range.

Source -- `man bash`, section EXIT STATUS, verbatim:

> The exit status of an executed command is the value returned by the
> waitpid system call or equivalent function. Exit statuses fall between
> 0 and 255, though, as explained below, the shell may use values above
> 125 specially. [...] When a command terminates on a fatal signal N,
> bash uses the value of 128+N as the exit status.
>
> If a command is not found, the child process created to execute it
> returns a status of 127. If a command is found but is not executable,
> the return status is 126.
>
> [...] All builtins return an exit status of 2 to indicate incorrect
> usage, generally invalid options or missing arguments.

Consequences:

* `126` -- found but not executable (e.g. permission denied).
* `127` -- command not found.
* `128+N` -- killed by signal N. Common: `130` = SIGINT (Ctrl-C, 128+2),
  `137` = SIGKILL (128+9), `143` = SIGTERM (128+15).
* Because `>125` is shell-special, do NOT assign your own meanings to
  `126`, `127`, or any `128+N` signal status (a signal-killed process).
  No custom code is truly collision-free -- Project conventions lists the
  ranges to avoid; keep yours low and documented.


## GNU / coreutils CLI convention: 0/1/2

Many standard tools follow 0 = success/match, 1 = no match/difference,
2 = real error. Use this shape for a tool whose "no result" is a normal
outcome a caller branches on.

Source -- `man grep`, section EXIT STATUS, verbatim:

> Normally the exit status is 0 if a line is selected, 1 if no lines were
> selected, and 2 if an error occurred.

Source -- `man diff`, verbatim:

> Exit status is 0 if inputs are the same, 1 if different, 2 if trouble.


## sysexits.h: preferred codes for CLI programs (64..78)

The BSD convention, shipped on Debian at `/usr/include/sysexits.h`. Use
these for a program's own, deliberate error categories. Base is 64 to
"reduce the possibility of clashing with other exit statuses that random
programs may already return".

Source -- `/usr/include/sysexits.h`, verbatim:

    #define EX_OK           0       /* successful termination */
    #define EX__BASE        64      /* base value for error messages */
    #define EX_USAGE        64      /* command line usage error */
    #define EX_DATAERR      65      /* data format error */
    #define EX_NOINPUT      66      /* cannot open input */
    #define EX_NOUSER       67      /* addressee unknown */
    #define EX_NOHOST       68      /* host name unknown */
    #define EX_UNAVAILABLE  69      /* service unavailable */
    #define EX_SOFTWARE     70      /* internal software error */
    #define EX_OSERR        71      /* system error (e.g., can't fork) */
    #define EX_OSFILE       72      /* critical OS file missing */
    #define EX_CANTCREAT    73      /* can't create (user) output file */
    #define EX_IOERR        74      /* input/output error */
    #define EX_TEMPFAIL     75      /* temp failure; user is invited to retry */
    #define EX_PROTOCOL     76      /* remote error in protocol */
    #define EX_NOPERM       77      /* permission denied */
    #define EX_CONFIG       78      /* configuration error */
    #define EX__MAX         78      /* maximum listed value */

Note `EX_USAGE` is 64, which collides with nothing shell-reserved, but
differs from bash builtins' own `2` for usage errors. Caveat: in this org
`77` and `78` are reserved SKIP codes (see Project conventions), so do NOT
use `EX_NOPERM` (77) or `EX_CONFIG` (78) in our scripts -- pick another
category or `exit 1`.


## systemd: service exit codes

We target `systemd`, not other init systems. These are what a `systemd`
service PROCESS returns and `systemd` records; the LSB set is included
because `systemd.exec` documents it. `systemd` layers its own `>=200`
codes on top for pre-exec setup failures.

Source -- `man systemd.exec`, section PROCESS EXIT CODES, verbatim:

C library basic codes:

> 0  EXIT_SUCCESS  Generic success code.
> 1  EXIT_FAILURE  Generic failure or unspecified error.

LSB service codes (a service may return these; `systemd` records them):

> 2  EXIT_INVALIDARGUMENT  Invalid or excess arguments.
> 3  EXIT_NOTIMPLEMENTED   Unimplemented feature.
> 4  EXIT_NOPERMISSION     The user has insufficient privileges.
> 5  EXIT_NOTINSTALLED     The program is not installed.
> 6  EXIT_NOTCONFIGURED    The program is not configured.
> 7  EXIT_NOTRUNNING       The program is not running.

Separately, the `systemctl` query verbs (`is-active`, `status`) report
their own small map (`0` active, nonzero otherwise; see `man systemctl`,
and note it varies by systemd version) -- do not conflate a service's
`7` with a `systemctl` result.

> The LSB specification suggests that error codes 200 and above are
> reserved for implementations.

`systemd` uses `200..24x` for failures between `fork()` and `execve()`
(e.g. `200 EXIT_CHDIR`, `203 EXIT_EXEC`, `226 EXIT_NAMESPACE`,
`228 EXIT_SECCOMP`, `231 EXIT_APPARMOR_PROFILE`). Do not assign custom
meanings in `>=200` for anything that runs under `systemd`.


## Project conventions (this org)

* No exit code is collision-free. Codes that carry a meaning elsewhere:
  `2`/`126`/`127`/`128+N` (shell), `64..78` (sysexits), `77`/`78` (SKIP,
  below), `124`/`125` (wrappers, below), `>=200` (systemd). Keep custom
  codes low (`1..63` collide least) and document each one.
* `77` and `78` are reserved SKIP codes: `77` == SKIP target-absent
  (`exit 77` / `return 77`), `78` == SKIP env-unmet. Two gates, different
  scope: the bash-style R-220 STATIC gate
  ([bash-style-guide.md](bash-style-guide.md)) hard-fails an unwaived
  `exit 77` / `return 77` in source (`77` only, not `78`); the
  `dist-ai-tests-all` RUNTIME harness classifies BOTH `77` and `78` as SKIP
  and fails the run on an UNAUTHORIZED skip only under a `--component`
  filter -- without it an unauthorized skip is reported SKIP and the run can
  still exit `0`. Authorize a legitimately-optional target with
  `--allow-skip` plus a `## style-ok: allow-skip:` waiver, never to turn a
  red run green. They override sysexits `EX_NOPERM` (77) / `EX_CONFIG`
  (78) -- do not use those in our scripts. If a script's final external
  command (e.g. `curl`) can itself exit `77`/`78` for another reason,
  translate that status so the harness does not misread it as a SKIP.
* `124` and `125` are wrapper-reserved: `timeout` returns `124` on timeout
  (`137` if it escalates to SIGKILL via `--kill-after`) and `125` on its
  own failure (as do `env`/`nice`/`nohup`/`chroot`). `dist-ai-tests-all`
  wraps every suite in `timeout --kill-after` and maps `124` to TIMEOUT --
  so a custom `124`/`125` is misread. Do not use either.
* A script's exit status is its last command's exit status; a plain final
  call forwards the code -- do not re-`exit $?` (R-103).
* Do not toggle `errexit` around a capture to read a code; use
  `rc=0; out=$(cmd) || rc=$?` (R-011).
* Document every custom non-zero code the script emits, at its `exit`
  site or in `--help`, so a caller can branch deterministically.


## Quick reference

    0          success (universal)
    1          generic failure
    2          misuse / builtin usage error (bash); "trouble" (GNU tools)
    1 / 2      GNU CLI: 1 = nothing-selected/differs, 2 = error (grep, diff)
    64..78     sysexits.h program error categories for CLIs (NOT 77/78 here)
    2..7       LSB service codes (systemd service process)
    77, 78     reserved SKIP here: 77 target-absent, 78 env-unmet
    124, 125   timeout/wrapper-reserved (124 = TIMEOUT in dist-ai-tests-all)
    126        found but not executable
    127        command not found
    128+N      killed by signal N (130=INT, 137=KILL, 143=TERM)
    200..      systemd pre-exec setup failures (do not reuse)
    1..63      least-colliding for custom codes (none is truly free)
