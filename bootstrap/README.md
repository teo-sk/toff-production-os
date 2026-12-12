# Bootstrap

Install Production OS templates into a Unity game repository.

## Usage

```bash
# From the Production OS repo
./bootstrap/bootstrap.sh --help

# Preview (no writes)
./bootstrap/bootstrap.sh --dry-run /absolute/path/to/game-repo

# Install missing files only (default)
./bootstrap/bootstrap.sh /absolute/path/to/game-repo

# Upgrade an existing install (preview, then apply)
./bootstrap/bootstrap.sh --upgrade --dry-run /absolute/path/to/game-repo
./bootstrap/bootstrap.sh --upgrade /absolute/path/to/game-repo

# Overwrite managed / project-owned files (destructive for those paths)
./bootstrap/bootstrap.sh --force /absolute/path/to/game-repo
./bootstrap/bootstrap.sh --upgrade --force /absolute/path/to/game-repo

# Regression tests (disposable fixtures only)
./bootstrap/tests/run-tests.sh
```

## Behavior

1. Accepts an explicit target path (canonicalized).  
2. Enforces **exact Git repository identity** when Git applies to the path.  
3. Detects Unity via `ProjectSettings/ProjectVersion.txt` (verified when present).  
4. Treats directory basename and discovered `.unity` files as **suggestions only** (`NEEDS_CONFIRMATION`).  
5. Skips existing files unless `--force`.  
6. Renders `AGENTS.md` with verified / inferred / unknown provenance; leaves TODOs for humans.  
7. Installs Cursor rules, selected docs templates, and `scripts/validate.sh`.  
8. Installs optional Unity 6000.3+ Android CI templates when missing:  
   `.github/workflows/android-ci.yml` and `Assets/Editor/AndroidCiBuild.cs`  
   (customize placeholders; set `UNITY_EMAIL` / `UNITY_PASSWORD` secrets — see `docs/ci-android-unity6.md`).  
9. Writes `docs/production-os-version.txt` with framework version.  
10. Prints a post-bootstrap report (verified vs inferred vs unknown).  

### `--upgrade`

Non-destructive upgrade for existing consumers (v0.2 / v0.3 / missing markers):

1. Detects installed version from `docs/production-os-version.txt` (legacy / missing → `unknown`).  
2. **Updates** framework-managed files (Cursor safety/coding rules, `scripts/validate.sh`, feature/ADR templates).  
3. **Preserves** project-owned files (`AGENTS.md`, `unity-architecture.mdc`, game docs, customized Android CI) unless `--force`.  
4. **Adds** newly introduced templates (e.g. Android CI workflow + `AndroidCiBuild.cs`) only when missing.  
5. Updates the version stamp to the framework `VERSION` (idempotent when already current).  
6. Prints an upgrade summary: `detected -> target | updated=N added=N preserved=N`.  

`--upgrade --dry-run` prints the same plan with **zero** writes.

**Never** runs against the Production OS repo itself.  
**Never** installs Unity packages (including Pipeline) or edits gameplay code / scenes / assets / `ProjectSettings`.  
**Never** launches Unity, creates remotes, commits, pushes, initializes Git, or rewrites Cursor MCP configuration.  
**Never** requires Unity CLI — projects without CLI/Pipeline remain valid consumers.

## Safety guarantees

### Git root identity

- The target directory is resolved to a canonical absolute path.
- If `git rev-parse --show-toplevel` succeeds for that path, the toplevel **must equal** the canonical target exactly.
- Nested directories that merely live inside a parent Git repository are **rejected**.
- Standalone Unity repositories whose Git root is the target are accepted.
- Bootstrap does **not** run `git init`.

### Symlink policy (conservative)

- Destination paths must remain **physically inside** the canonical target root.
- Any **symlink component** in a managed destination path (intermediate directory or leaf file) is **rejected**.
- Bootstrap never follows a destination symlink to write outside the target.
- `--force` does **not** bypass these checks and will not overwrite through a symlink.
- Symlinked target paths themselves are refused; pass the real repository directory.

### Dry-run

- `--dry-run` prints the planned actions and report only.
- It performs **no writes** to the target (no files, directories, or marker updates).
- Works with `--upgrade` (prints update / add / preserve plan).

### Existing-file protection

- Default install mode **skips** existing managed files (including game-specific `AGENTS.md` and `.cursor/rules`).
- `--upgrade` refreshes framework-managed files but **preserves** project-owned paths unless `--force`.
- `--force` may overwrite those paths **only after** destination safety checks pass.
- `--force` cannot be used to escape the target via symlinks or path tricks.

### Verified vs inferred configuration

| Value | Provenance |
|---|---|
| Unity project / editor version from `ProjectSettings/ProjectVersion.txt` | **Verified** when the file is readable |
| Git toplevel == target | **Verified** when Git applies and matches |
| Game name from directory basename | **Inferred** — `NEEDS_CONFIRMATION`, not product identity |
| `.unity` files under `Assets/Scenes` | **Candidates only** — never assumed to be the main scene |
| Layout, namespaces, platforms, one-liner, architecture | **Unknown / TODO** until a human fills them |

The report lists verified, inferred, and unknown values explicitly. Weak heuristics never silently become authoritative gameplay or architecture claims.

## Known limitations

- **TOCTOU:** Safety checks run immediately before each write. A concurrent process could still replace a path component with a symlink between check and write. Run against trusted local directories; do not race the bootstrap.
- Physical containment uses `realpath` / `python3` canonicalization; exotic network filesystems may differ.
- Missing Unity metadata is reported honestly; templates may still be installed for docs/rules onboarding.
- Upgrade uses selective file classes, not a full three-way merge of arbitrarily customized consumer files. Review `--upgrade --dry-run` output; use `--force` only after inspecting diffs for project-owned paths.
- Existing **v0.2** / **v0.3** projects can adopt 0.4.0 via `--upgrade` (framework refresh + missing Android CI templates). Prefer `--upgrade --dry-run` first.

## Optional Unity capability detection

From the Production OS repository (read-only; does not mutate the game):

```bash
./scripts/unity-capability-detect.sh /absolute/path/to/game-repo
```

See [docs/unity-tooling.md](../docs/unity-tooling.md). Bootstrap does **not** install this script into games.

## After bootstrap

1. Confirm every `NEEDS_CONFIRMATION` / `TODO` in `AGENTS.md` and docs.  
2. Align doc filenames with any existing project convention.  
3. Configure `scripts/validate.config.sh` if needed.  
4. If using Android CI templates: rename `MyGame` / `mygame` placeholders and configure GitHub secrets (`UNITY_EMAIL`, `UNITY_PASSWORD`).  
5. Human review before first commit.  
