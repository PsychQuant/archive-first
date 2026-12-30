# archive-first

Protect your files from AI-assisted deletion with the Archive-First strategy.

## What it does

The plugin adds three PreToolUse hooks. Each one looks at a tool call before Claude Code runs it and denies the call if it touches an `archive/` or `archived/` directory:

| Hook (tool) | Denies | How it decides |
|-------------|--------|----------------|
| `Bash` | `rm`, `rmdir` or `unlink` commands that mention a path in `archive/` or `archived/`, or the whole directory without a trailing slash (`rm -rf ./archived`) | Splits the command text at `;`, `&&`, `\|\|` and newlines, then denies if any piece contains `rm`, `rmdir` or `unlink` as a whole word **and** one of these: the text `archive/` or `archived/`; the whole name `archived` anywhere in the piece; the whole name `archive` after `rm`, `rmdir` or `unlink` plus a space. A name that touches a letter, digit, `_`, `.` or `-` is not whole, so `rm archive.tar` is allowed, and so is `git archive HEAD \| xargs rm` |
| `Write` | Creating or overwriting a file inside an `archive/` or `archived/` directory | The file path contains `/archive/` or `/archived/` |
| `Edit` | Editing a file inside an `archive/` or `archived/` directory | Same path rule as `Write` |

Only these three tools are checked. There is no PostToolUse hook and no file flag: since 2.0.0 the plugin no longer uses `chflags`, so archived files are protected only while changes go through these hooks. You, your editor and other programs can still change or delete them.

> Both `archive/` (preferred for new directories — matches `git archive`, macOS Archive Utility, Gmail) and `archived/` (legacy, still common) are protected. They differ only in the `Bash` hook, and only when no slash follows the name: `archived` counts anywhere in the same piece as the `rm`, `archive` only after the `rm`, because `archive` is also an ordinary word (see [Limits](#limits-the-hooks-match-text-not-effects)). See the [Archive-First Defense blog post](https://che-cheng.vercel.app/blog/vibe-coding-data-loss) Naming Note section for the design history.

## Commands

### `/archive-first:archive-files [path]`

Copy a directory (or the current working directory, if no path is given) to `./archived/` with a timestamp, as a regression baseline before AI-assisted reorganization.

```
/archive-first:archive-files ./src
# Creates: ./archived/src-20260310-143022
```

The copy is an ordinary directory; the hooks are what protect it.

### `/archive-first:archived-unlock`

Turn protection off by creating the flag file `~/.cache/archive-first/disabled`. While that file exists, all three hooks let every call through.

The flag lives in your home directory, so it turns protection off for every project and every Claude Code session of your user account until you lock again.

### `/archive-first:archived-lock`

Turn protection back on by deleting `~/.cache/archive-first/disabled`. Protection is on by default (no flag file).

You can also toggle it by hand:

```bash
mkdir -p ~/.cache/archive-first && touch ~/.cache/archive-first/disabled   # off
rm -f ~/.cache/archive-first/disabled                                      # on
```

## How it works

**Before AI restructures your files:**
```bash
/archive-first:archive-files ./my-project
```

**During AI work:** the hooks deny
1. any `rm`/`rmdir`/`unlink` command that mentions an `archive/` or `archived/` path (`Bash`)
2. any `Write` or `Edit` of a file inside an `archive/` or `archived/` directory

When a call is denied, Claude sees: "Blocked: … Use /archive-first:archived-unlock to disable protection first."

**If something goes wrong:** copy the baseline back. Copying out of `archived/` is not blocked, so no unlock is needed:
```bash
cp -r ./archived/my-project-20260310-143022 ./my-project-restored
```

**To clean up old baselines:**
```bash
/archive-first:archived-unlock
rm -rf ./archived/my-project-20260310-143022
/archive-first:archived-lock
```

## Limits: the hooks match text, not effects

The `Bash` hook reads the command as text. It does not know which files a command will actually touch, so some deletions slip through and some harmless commands are denied.

**Not blocked** (these can still remove archived files):

| Command | Why it gets through |
|---------|---------------------|
| `find ./archive -exec rm -rf {} +` or `ls -d archive \| xargs rm -rf` | `archive` without a slash counts only after `rm`, `rmdir` or `unlink`, and here it comes first. The same commands with `archived` are denied |
| `d=archived; rm -rf "$d/src"` | The path is in a variable |
| `cd archived/; rm -rf ./*` | The piece with `rm` does not name the directory |
| `mv archived/src /tmp/trash` | `mv` is not checked |
| `find archived/ -name "*.bak" -delete` | No `rm`, `rmdir` or `unlink` word |
| `rm -rf \` with `  archived/src` on the next line | The command is also split at newlines, so the line with `rm` does not name the directory (a backslash line continuation) |
| `rm -rf Archived/src` | The match is case-sensitive. On a case-insensitive disk (the macOS default) `Archived/` is the same directory as `archived/`, so this deletes `archived/src`. `Write` and `Edit` have the same gap |

The same goes for scripts in other languages (for example Python's `shutil.rmtree`), output redirection such as `: > archived/notes.md`, and any tool other than `Bash`, `Write` and `Edit`. The flag file is not protected either: a `Bash` call that creates `~/.cache/archive-first/disabled` is allowed.

**Blocked even though harmless:**

| Command or path | Why it is denied |
|-----------------|------------------|
| `echo "never rm anything in archived/"` | The text contains the word `rm` and `archived/` |
| `docker run --rm -v "$PWD/archive/:/data" alpine ls /data` | `--rm` counts as the word `rm`. With `archived` it is denied without the slash too (`"$PWD/archived:/data"`) |
| `git commit -m "rm old archive"` | The message has `archive` after the word `rm` |
| `rm -f tmp.txt & git archive HEAD > a.tar` or `rm -v tmp.txt \| tee archive` | A single `&` or `\|` does not split the command, so `archive` comes after `rm` in the same piece |
| `rm "archive 2.zip"` | The space ends the name, so `archive` counts as a whole name |
| `rm -f build/old.log my-archive/README.txt` | `my-archive/` ends in `archive/` |
| `Write`/`Edit` to `docs/archive/2024-notes.md` | Any directory named `archive` or `archived` is protected, not only baselines made by `/archive-first:archive-files` |

Treat the hooks as a guard against an accidental `rm`, not as a sandbox.

## Requirements

- **`jq`** on your `PATH`. The hooks use it to read the tool call and to write the deny response. If `jq` is missing, the hooks exit without denying anything, so **nothing is blocked**.
- A POSIX shell with `grep`, `sed` and `tr`.

The hooks use no macOS-specific commands. The `Bash` hook splits at `&&` and `||` without relying on `\n` in a `sed` replacement, which POSIX does not define. This has not been tested on macOS.

## Background

Read the full rationale: [Your AI Coding Agent Will Delete Your Files: The Archive-First Defense](https://che-cheng.vercel.app/blog/vibe-coding-data-loss)
