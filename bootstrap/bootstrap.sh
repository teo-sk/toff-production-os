#!/usr/bin/env bash
# Install TOFF Production OS templates into a Unity game repository.
# Default: non-destructive (skip existing files). Never writes outside TARGET.
#
# Modes:
# - Fresh install (default): copy missing templates; skip existing unless --force.
# - --upgrade: refresh framework-managed files; add missing project-owned templates
#   (including new v0.4 Android CI files); never overwrite project-owned paths
#   unless --force; update docs/production-os-version.txt to the framework VERSION.
#
# Safety policy (conservative):
# - Target must resolve to a canonical directory; writes stay physically inside it.
# - Managed destination paths must not contain symlink components (including the
#   leaf). Symlinks are rejected rather than followed.
# - If Git is present for the target path, the Git toplevel must equal the
#   canonical target exactly (nested paths in a parent repo are rejected).
# - Directory-name / first-scene heuristics are suggestions only (NEEDS_CONFIRMATION).
#
# TOCTOU: checks happen before each write; a concurrent process could still
# replace a path component with a symlink between check and write. Run against
# trusted local directories; do not race the bootstrap.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OS_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
OS_VERSION="$(tr -d '[:space:]' < "${OS_ROOT}/VERSION" 2>/dev/null || echo "unknown")"
TEMPLATES="${OS_ROOT}/templates"

DRY_RUN=0
FORCE=0
UPGRADE=0
TARGET=""

usage() {
  cat <<EOF
Usage: bootstrap.sh [options] <target-game-repo>

Install or upgrade Production OS templates in an existing or new Unity game Git repo.

Options:
  --dry-run   Print actions only; write nothing
  --force     Overwrite existing managed / project-owned files (destructive for those paths)
  --upgrade   Non-destructive upgrade: refresh framework-managed files, add missing
              project-owned templates, update the installed version stamp
  --help      Show this help

Defaults are non-destructive: existing files are skipped unless --force.
With --upgrade, framework-managed files are refreshed; project-owned files are
preserved unless --force. Combine with --dry-run to preview an upgrade plan.

File classes (upgrade):
  framework-managed  Cursor safety/coding rules, validate.sh, feature/ADR templates
                     — updated on --upgrade
  project-owned      AGENTS.md, unity-architecture.mdc, game docs (status/GDD/…),
                     Android CI workflow + Editor build script when already present
                     — preserved on --upgrade; added only when missing
                     (use --force to overwrite)

Safety:
  - Refuses the Production OS repository itself.
  - Requires Git toplevel == canonical target when Git applies to the path.
  - Rejects destination paths with symlink components (never follows them).
  - --force cannot bypass destination safety checks.

Does not: create remotes, commit, init Git, install Unity packages, modify
gameplay code/scenes/assets, or launch Unity.
Does not write outside <target-game-repo>.
EOF
}

log() { printf '%s\n' "$*"; }
action() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log "DRY-RUN: $*"
  else
    log "DO: $*"
  fi
}

die() { echo "ERROR: $*" >&2; exit 1; }

# Resolve an existing path to its physical (symlink-free) absolute form.
canonical_existing() {
  local p="$1"
  if command -v realpath >/dev/null 2>&1; then
    realpath "${p}"
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "${p}"
  else
    (cd "${p}" && pwd -P)
  fi
}

# Absolute path without requiring the leaf to exist; does not resolve leaf symlinks.
absolute_path() {
  local p="$1"
  if [[ "${p}" = /* ]]; then
    printf '%s\n' "${p}"
  else
    printf '%s/%s\n' "$(pwd -P)" "${p}"
  fi
}

# Collapse . and .. without resolving symlinks (lexical only).
lexical_normalize() {
  local p="$1"
  python3 -c '
import os, sys
print(os.path.normpath(sys.argv[1]))
' "${p}"
}

is_physically_inside() {
  local candidate="$1"
  local root="$2"
  [[ "${candidate}" == "${root}" || "${candidate}" == "${root}/"* ]]
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --force) FORCE=1; shift ;;
    --upgrade) UPGRADE=1; shift ;;
    --help|-h) usage; exit 0 ;;
    --) shift; break ;;
    -*) die "unknown option: $1 (see --help)" ;;
    *)
      if [[ -n "${TARGET}" ]]; then
        die "unexpected extra argument: $1"
      fi
      TARGET="$1"
      shift
      ;;
  esac
done

[[ -n "${TARGET}" ]] || { usage; die "target path required"; }

# Prefer python3 for portable path logic; fall back carefully.
if ! command -v python3 >/dev/null 2>&1 && ! command -v realpath >/dev/null 2>&1; then
  die "need python3 or realpath for safe path resolution"
fi

OS_ABS="$(canonical_existing "${OS_ROOT}")"

# Resolve target absolute path without writing (dry-run may target a missing dir).
# --upgrade requires an existing target directory.
if [[ -e "${TARGET}" || -L "${TARGET}" ]]; then
  if [[ -L "${TARGET}" ]]; then
    die "refusing symlinked target path: ${TARGET} (pass the real repository directory)"
  fi
  if [[ ! -d "${TARGET}" ]]; then
    die "target must be a directory: ${TARGET}"
  fi
  TARGET_ABS="$(canonical_existing "${TARGET}")"
else
  if [[ "${UPGRADE}" -eq 1 ]]; then
    die "--upgrade requires an existing target directory: ${TARGET}"
  fi
  parent_dir="$(dirname "${TARGET}")"
  base_name="$(basename "${TARGET}")"
  if [[ -d "${parent_dir}" ]]; then
    parent_phys="$(canonical_existing "${parent_dir}")"
    TARGET_ABS="$(lexical_normalize "${parent_phys}/${base_name}")"
  else
    TARGET_ABS="$(lexical_normalize "$(absolute_path "${TARGET}")")"
  fi
  log "NOTE: target does not exist yet: ${TARGET_ABS}"
  if [[ "${DRY_RUN}" -eq 0 ]]; then
    mkdir -p "${TARGET_ABS}"
    TARGET_ABS="$(canonical_existing "${TARGET_ABS}")"
  fi
fi

TARGET_PHYS="${TARGET_ABS}"
if [[ -d "${TARGET_ABS}" ]]; then
  TARGET_PHYS="$(canonical_existing "${TARGET_ABS}")"
  TARGET_ABS="${TARGET_PHYS}"
fi

if [[ "${TARGET_ABS}" == "${OS_ABS}" ]] || is_physically_inside "${TARGET_ABS}" "${OS_ABS}"; then
  die "refusing to bootstrap into the Production OS repository itself (${OS_ABS})"
fi

INSTALLED=()
SKIPPED=()
WOULD_OVERWRITE=()
UPDATED=()
ADDED=()
PRESERVED=()
DISCOVERED=()
VERIFIED=()
INFERRED=()
UNKNOWN=()

record_install() { INSTALLED+=("$1"); }
record_skip() { SKIPPED+=("$1"); }
record_overwrite() { WOULD_OVERWRITE+=("$1"); }
record_updated() { UPDATED+=("$1"); }
record_added() { ADDED+=("$1"); }
record_preserved() { PRESERVED+=("$1"); }
discover() { DISCOVERED+=("$1"); }
note_verified() { VERIFIED+=("$1"); }
note_inferred() { INFERRED+=("$1"); }
note_unknown() { UNKNOWN+=("$1"); }

# Read installed Production OS version from the target marker (legacy-safe).
# Prints: version string, or "unknown" when missing/unreadable.
detect_installed_version() {
  local marker="${TARGET_ABS}/docs/production-os-version.txt"
  local line=""
  local ver=""

  if [[ ! -f "${marker}" ]]; then
    printf '%s\n' "unknown"
    return 0
  fi
  if [[ -L "${marker}" ]]; then
    # Symlink marker is a safety issue later; version detect still reports unknown.
    printf '%s\n' "unknown"
    return 0
  fi

  # Preferred: "toff-production-os X.Y.Z"
  line="$(head -n 1 "${marker}" 2>/dev/null || true)"
  if [[ "${line}" =~ [Tt][Oo][Ff][Ff]-production-os[[:space:]]+([0-9]+([.][0-9A-Za-z+-]*)*) ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
    return 0
  fi
  # Legacy / loose: first semver-ish token on first non-empty line
  ver="$(sed -n 's/.*\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\).*/\1/p; T; q' "${marker}" 2>/dev/null || true)"
  if [[ -n "${ver}" ]]; then
    printf '%s\n' "${ver}"
    return 0
  fi
  printf '%s\n' "unknown"
}

INSTALLED_VERSION="unknown"
if [[ -d "${TARGET_ABS}" ]]; then
  INSTALLED_VERSION="$(detect_installed_version)"
fi

# Exact Git repository identity: if Git applies to this path, toplevel must equal target.
enforce_git_identity() {
  local top=""
  if [[ ! -d "${TARGET_ABS}" ]]; then
    # Dry-run against a not-yet-created path: no Git identity to enforce yet.
    discover "git: unknown (target does not exist yet)"
    discover "git-identity: unverified (target missing)"
    return 0
  fi

  if top="$(git -C "${TARGET_ABS}" rev-parse --show-toplevel 2>/dev/null)"; then
    top="$(canonical_existing "${top}")"
    if [[ "${top}" != "${TARGET_ABS}" ]]; then
      die "target is not an independent Git repository root (target=${TARGET_ABS}, git-toplevel=${top}). Bootstrap only accepts the repository root, not a nested directory."
    fi
    discover "git: yes (toplevel=${top})"
    discover "git-identity: VERIFIED (exact match)"
    note_verified "git-identity: ${top}"
  else
    discover "git: NO — initialize a Git repo at the target root before relying on agent workflows (bootstrap will not init Git)"
    discover "git-identity: none (not a Git directory)"
    note_unknown "git-identity (not a Git directory)"
  fi
}

# Reject destinations that escape TARGET or involve symlinks.
# Conservative policy: any symlink component in the destination path is an error.
assert_safe_destination() {
  local dest="$1"
  local normalized
  local cur
  local parent
  local phys

  normalized="$(lexical_normalize "${dest}")"

  if [[ "${normalized}" != "${TARGET_ABS}" && "${normalized}" != "${TARGET_ABS}/"* ]]; then
    die "refusing path outside target: ${dest} (target=${TARGET_ABS})"
  fi

  # Walk every existing component from leaf toward root; reject symlinks.
  cur="${normalized}"
  while [[ -n "${cur}" && "${cur}" != "/" ]]; do
    if [[ -L "${cur}" ]]; then
      die "refusing destination with symlink component: ${cur} (dest=${normalized}). Bootstrap never follows destination symlinks."
    fi
    if [[ "${cur}" == "${TARGET_ABS}" ]]; then
      break
    fi
    parent="$(dirname "${cur}")"
    [[ "${parent}" == "${cur}" ]] && break
    cur="${parent}"
  done

  # If the destination already exists, require physical containment under TARGET.
  if [[ -e "${normalized}" ]]; then
    phys="$(canonical_existing "${normalized}")"
    if ! is_physically_inside "${phys}" "${TARGET_PHYS}"; then
      die "destination resolves outside target: ${normalized} -> ${phys} (target=${TARGET_PHYS})"
    fi
  else
    # Deepest existing ancestor must be physically inside TARGET.
    cur="$(dirname "${normalized}")"
    while [[ ! -e "${cur}" && "${cur}" != "/" && "${cur}" != "." ]]; do
      cur="$(dirname "${cur}")"
    done
    if [[ -e "${cur}" ]]; then
      if [[ -L "${cur}" ]]; then
        die "refusing destination under symlink ancestor: ${cur} (dest=${normalized})"
      fi
      phys="$(canonical_existing "${cur}")"
      if ! is_physically_inside "${phys}" "${TARGET_PHYS}"; then
        die "destination ancestor resolves outside target: ${cur} -> ${phys} (dest=${normalized}, target=${TARGET_PHYS})"
      fi
    fi
  fi
}

# Create parent directories without following symlink escapes (re-check after mkdir).
safe_mkdir_parent() {
  local dest="$1"
  local parent
  parent="$(dirname "${dest}")"
  assert_safe_destination "${parent}"
  if [[ ! -d "${parent}" ]]; then
    mkdir -p "${parent}"
  fi
  assert_safe_destination "${dest}"
}

# Leaf write target must be absent or a singly-linked regular file.
# Rejects directories (cp would nest / follow inner names), sockets, and hard links
# whose shared inode could live outside the target.
assert_safe_leaf_file() {
  local dest="$1"
  local nlink

  assert_safe_destination "${dest}"

  if [[ -L "${dest}" ]]; then
    die "refusing to write through symlinked destination: ${dest}"
  fi
  if [[ -e "${dest}" ]]; then
    if [[ ! -f "${dest}" ]]; then
      die "refusing non-regular destination (not a plain file): ${dest}"
    fi
    nlink="$(python3 -c 'import os,sys; print(os.lstat(sys.argv[1]).st_nlink)' "${dest}")"
    if [[ "${nlink}" -gt 1 ]]; then
      die "refusing multiply-linked destination: ${dest} (nlink=${nlink}; overwrite would mutate shared inode)"
    fi
  fi
}

# --- Discovery (conservative) ------------------------------------------------

GAME_NAME="TODO_GAME_NAME"
GAME_NAME_STATUS="unknown"
GAME_ONE_LINER="TODO one-line description — NEEDS_CONFIRMATION"
UNITY_VERSION="TODO"
UNITY_VERSION_STATUS="unknown"
PRIMARY_SCENE="TODO Assets/Scenes/Main.unity — NEEDS_CONFIRMATION"
PRIMARY_SCENE_STATUS="unknown"
PROJECT_LAYOUT="TODO describe Assets/ layout — NEEDS_CONFIRMATION"
NAMESPACES="TODO — NEEDS_CONFIRMATION"
ARCHITECTURE_CONSTRAINTS="TODO document architecture constraints for this game — NEEDS_CONFIRMATION"
TARGET_PLATFORMS="TODO — NEEDS_CONFIRMATION"
SCENE_CANDIDATES=()

enforce_git_identity

if [[ "${UPGRADE}" -eq 1 ]]; then
  discover "mode: upgrade (detected_installed_version=${INSTALLED_VERSION} -> target=${OS_VERSION})"
else
  discover "mode: install"
fi

if [[ -f "${TARGET_ABS}/ProjectSettings/ProjectVersion.txt" ]]; then
  discover "unity-project: yes (ProjectSettings/ProjectVersion.txt present)"
  note_verified "unity-project: ProjectSettings/ProjectVersion.txt"
  UNITY_VERSION="$(sed -n 's/^m_EditorVersion:[[:space:]]*//p' "${TARGET_ABS}/ProjectSettings/ProjectVersion.txt" | head -n 1 | tr -d '\r')"
  if [[ -n "${UNITY_VERSION}" ]]; then
    UNITY_VERSION_STATUS="verified"
    discover "unity-version: ${UNITY_VERSION} (VERIFIED from ProjectVersion.txt)"
    note_verified "unity-version: ${UNITY_VERSION}"
  else
    UNITY_VERSION="TODO"
    UNITY_VERSION_STATUS="unknown"
    discover "unity-version: unreadable in ProjectVersion.txt"
    note_unknown "unity-version"
  fi
else
  discover "unity-project: NO ProjectSettings/ProjectVersion.txt (still installing docs/rules templates)"
  note_unknown "unity-project (missing ProjectSettings/ProjectVersion.txt)"
  note_unknown "unity-version"
fi

if [[ -f "${TARGET_ABS}/AGENTS.md" ]]; then
  discover "existing AGENTS.md: yes (project-owned; protected on --upgrade unless --force)"
fi
if [[ -d "${TARGET_ABS}/.cursor/rules" ]]; then
  discover "existing .cursor/rules: yes (framework rules refresh on --upgrade; unity-architecture is project-owned)"
fi

# Directory basename is a suggestion only — never treated as confirmed product identity.
suggested_name="$(basename "${TARGET_ABS}")"
GAME_NAME="TODO_CONFIRM_GAME_NAME (suggested dirname: ${suggested_name})"
GAME_NAME_STATUS="inferred"
discover "game-name: INFERRED from directory basename '${suggested_name}' — NEEDS_CONFIRMATION (not product identity)"
note_inferred "game-name: ${suggested_name} (dirname suggestion only)"

# Scene files are candidates only; never assume the first .unity is the main scene.
if [[ -d "${TARGET_ABS}/Assets/Scenes" ]]; then
  while IFS= read -r -d '' scene; do
    SCENE_CANDIDATES+=("${scene#"${TARGET_ABS}/"}")
  done < <(find "${TARGET_ABS}/Assets/Scenes" -maxdepth 2 -type f -name '*.unity' -print0 2>/dev/null | sort -z || true)
fi
if ((${#SCENE_CANDIDATES[@]})); then
  PRIMARY_SCENE="TODO_CONFIRM_PRIMARY_SCENE — NEEDS_CONFIRMATION (candidates: ${SCENE_CANDIDATES[*]})"
  PRIMARY_SCENE_STATUS="inferred"
  discover "primary-scene: UNCONFIRMED — found ${#SCENE_CANDIDATES[@]} candidate(s) under Assets/Scenes (not assumed main)"
  for s in "${SCENE_CANDIDATES[@]}"; do
    discover "  scene-candidate: ${s}"
    note_inferred "scene-candidate: ${s}"
  done
  note_unknown "primary-scene (candidates listed; not authoritative)"
else
  discover "primary-scene: unknown (no .unity under Assets/Scenes)"
  note_unknown "primary-scene"
fi

note_unknown "game-one-liner"
note_unknown "project-layout"
note_unknown "namespaces"
note_unknown "architecture-constraints"
note_unknown "target-platforms"

render_agents() {
  local src="${TEMPLATES}/AGENTS.template.md"
  local out="$1"
  sed \
    -e "s/{{GAME_NAME}}/${GAME_NAME//\//\\/}/g" \
    -e "s/{{GAME_ONE_LINER}}/${GAME_ONE_LINER//\//\\/}/g" \
    -e "s/{{OS_VERSION}}/${OS_VERSION//\//\\/}/g" \
    -e "s/{{UNITY_VERSION}}/${UNITY_VERSION//\//\\/}/g" \
    -e "s|{{PRIMARY_SCENE}}|${PRIMARY_SCENE}|g" \
    -e "s|{{PROJECT_LAYOUT}}|${PROJECT_LAYOUT}|g" \
    -e "s|{{NAMESPACES_OR_TODO}}|${NAMESPACES}|g" \
    -e "s|{{ARCHITECTURE_CONSTRAINTS_OR_TODO}}|${ARCHITECTURE_CONSTRAINTS}|g" \
    "${src}" > "${out}"
}

render_placeholders_to() {
  local src="$1"
  local dest="$2"
  sed \
    -e "s/{{GAME_NAME}}/${GAME_NAME//\//\\/}/g" \
    -e "s/{{UNITY_VERSION}}/${UNITY_VERSION//\//\\/}/g" \
    -e "s/{{OS_VERSION}}/${OS_VERSION//\//\\/}/g" \
    -e "s|{{PRIMARY_SCENE}}|${PRIMARY_SCENE}|g" \
    -e "s|{{PROJECT_LAYOUT}}|${PROJECT_LAYOUT}|g" \
    -e "s|{{TARGET_PLATFORMS}}|${TARGET_PLATFORMS}|g" \
    "${src}" > "${dest}"
}

# Write content to dest (copy or render). Caller must have already decided to write.
write_managed_file() {
  local src="$1"
  local dest="$2"
  local mode="${3:-copy}" # copy | agents | rendered

  assert_safe_leaf_file "${dest}"
  safe_mkdir_parent "${dest}"
  # Re-check immediately before write (TOCTOU / nested symlink / hard-link races).
  assert_safe_leaf_file "${dest}"
  case "${mode}" in
    agents) render_agents "${dest}" ;;
    rendered) render_placeholders_to "${src}" "${dest}" ;;
    *) cp --remove-destination "${src}" "${dest}" 2>/dev/null || {
         # Portable fallback: unlink then copy so we never open a shared inode.
         rm -f "${dest}"
         cp "${src}" "${dest}"
       } ;;
  esac
  if [[ "${dest}" == *.sh ]]; then
    chmod +x "${dest}"
  fi
}

# ownership: framework | project
# Fresh install: skip existing unless --force (both classes).
# Upgrade:
#   framework → update existing (refresh); add if missing
#   project   → preserve existing unless --force; add if missing
install_managed() {
  local src="$1"
  local dest="$2"
  local ownership="${3:-framework}" # framework | project
  local mode="${4:-copy}"           # copy | agents | rendered
  local rel="${dest#"${TARGET_ABS}/"}"

  # Symlink-component policy always; leaf regular-file / hard-link checks only when writing.
  assert_safe_destination "${dest}"

  if [[ -e "${dest}" || -L "${dest}" ]]; then
    if [[ -L "${dest}" ]]; then
      die "refusing to write through symlinked destination: ${dest}"
    fi

    if [[ "${UPGRADE}" -eq 1 ]]; then
      if [[ "${ownership}" == "framework" ]]; then
        assert_safe_leaf_file "${dest}"
        record_overwrite "${dest}"
        action "upgrade update ${rel} (framework-managed)"
        if [[ "${DRY_RUN}" -eq 0 ]]; then
          write_managed_file "${src}" "${dest}" "${mode}"
        fi
        record_updated "${rel}"
        record_install "${dest} (upgraded)"
        return 0
      fi
      # project-owned on upgrade
      if [[ "${FORCE}" -eq 1 ]]; then
        assert_safe_leaf_file "${dest}"
        record_overwrite "${dest}"
        action "upgrade overwrite ${rel} (project-owned; --force)"
        if [[ "${DRY_RUN}" -eq 0 ]]; then
          write_managed_file "${src}" "${dest}" "${mode}"
        fi
        record_updated "${rel}"
        record_install "${dest} (overwritten)"
      else
        record_preserved "${rel}"
        record_skip "${dest} (project-owned; preserved on --upgrade)"
        action "preserve ${rel} (project-owned)"
      fi
      return 0
    fi

    # Fresh install path
    if [[ "${FORCE}" -eq 1 ]]; then
      assert_safe_leaf_file "${dest}"
      record_overwrite "${dest}"
      action "overwrite ${dest}"
      if [[ "${DRY_RUN}" -eq 0 ]]; then
        write_managed_file "${src}" "${dest}" "${mode}"
      fi
      record_install "${dest} (overwritten)"
    else
      record_skip "${dest} (exists; use --force to overwrite)"
      action "skip existing ${dest}"
    fi
    return 0
  fi

  # Missing destination → install / add (leaf checks run inside write_managed_file)
  if [[ "${UPGRADE}" -eq 1 ]]; then
    action "upgrade add ${rel} (${ownership})"
    if [[ "${DRY_RUN}" -eq 0 ]]; then
      write_managed_file "${src}" "${dest}" "${mode}"
    fi
    record_added "${rel}"
    record_install "${dest}"
  else
    action "install ${dest}"
    if [[ "${DRY_RUN}" -eq 0 ]]; then
      write_managed_file "${src}" "${dest}" "${mode}"
    fi
    record_install "${dest}"
  fi
}

# --- Install / upgrade plan --------------------------------------------------

# Project-owned: game identity + customized architecture + game docs + CI adapters
install_managed "${TEMPLATES}/AGENTS.template.md" "${TARGET_ABS}/AGENTS.md" project agents
install_managed "${TEMPLATES}/cursor/rules/unity-architecture.mdc" "${TARGET_ABS}/.cursor/rules/unity-architecture.mdc" project

# Framework-managed Cursor rules (safety / delivery / coding / assets)
install_managed "${TEMPLATES}/cursor/rules/task-delivery.mdc" "${TARGET_ABS}/.cursor/rules/task-delivery.mdc" framework
install_managed "${TEMPLATES}/cursor/rules/unity-mcp-safety.mdc" "${TARGET_ABS}/.cursor/rules/unity-mcp-safety.mdc" framework
install_managed "${TEMPLATES}/cursor/rules/coding-and-tests.mdc" "${TARGET_ABS}/.cursor/rules/coding-and-tests.mdc" framework
install_managed "${TEMPLATES}/cursor/rules/assets-and-scenes.mdc" "${TARGET_ABS}/.cursor/rules/assets-and-scenes.mdc" framework

# Project-owned game docs (rendered placeholders on first install / missing only)
install_managed "${TEMPLATES}/docs/status.template.md" "${TARGET_ABS}/docs/00-status.md" project rendered
install_managed "${TEMPLATES}/docs/gdd.template.md" "${TARGET_ABS}/docs/GDD.md" project rendered
install_managed "${TEMPLATES}/docs/architecture.template.md" "${TARGET_ABS}/docs/ARCHITECTURE.md" project rendered
install_managed "${TEMPLATES}/docs/art-direction.template.md" "${TARGET_ABS}/docs/03-art-direction.md" project rendered
install_managed "${TEMPLATES}/docs/qa-plan.template.md" "${TARGET_ABS}/docs/05-qa-plan.md" project rendered
install_managed "${TEMPLATES}/docs/release-plan.template.md" "${TARGET_ABS}/docs/06-release-plan.md" project rendered

# Framework-managed doc templates / scripts
install_managed "${TEMPLATES}/docs/feature.template.md" "${TARGET_ABS}/docs/features/_template.md" framework
install_managed "${TEMPLATES}/docs/adr.template.md" "${TARGET_ABS}/docs/decisions/ADR-000-template.md" framework
install_managed "${TEMPLATES}/docs/tooling-completion-report.template.md" "${TARGET_ABS}/docs/features/_tooling-completion-report.md" framework
install_managed "${TEMPLATES}/scripts/validate.sh" "${TARGET_ABS}/scripts/validate.sh" framework
install_managed "${TEMPLATES}/scripts/validate.config.sh.example" "${TARGET_ABS}/scripts/validate.config.sh.example" framework

# Optional Unity 6000.3+ Android CI — project-owned once present; add when missing
install_managed "${TEMPLATES}/.github/workflows/android-ci.yml" "${TARGET_ABS}/.github/workflows/android-ci.yml" project
install_managed "${TEMPLATES}/unity/Editor/AndroidCiBuild.cs" "${TARGET_ABS}/Assets/Editor/AndroidCiBuild.cs" project

# Marker file recording OS version
MARKER="${TARGET_ABS}/docs/production-os-version.txt"
MARKER_REL="docs/production-os-version.txt"
assert_safe_destination "${MARKER}"

write_version_marker() {
  local boot_utc="$1"
  local upgraded_line="${2:-}"
  assert_safe_leaf_file "${MARKER}"
  # Replace via temp+rename so hard-linked outside victims are never truncated in place.
  local tmp
  tmp="${MARKER}.tmp.$$"
  {
    printf 'toff-production-os %s\n' "${OS_VERSION}"
    printf 'bootstrapped_utc %s\n' "${boot_utc}"
    if [[ -n "${upgraded_line}" ]]; then
      printf 'upgraded_utc %s\n' "${upgraded_line}"
    fi
  } > "${tmp}"
  mv -f "${tmp}" "${MARKER}"
}

if [[ "${UPGRADE}" -eq 1 ]]; then
  # Always ensure marker reflects OS_VERSION on upgrade; keep prior bootstrapped_utc when present.
  if [[ -L "${MARKER}" ]]; then
    die "refusing to write through symlinked destination: ${MARKER}"
  fi
  marker_needs_write=1
  prior_boot=""
  if [[ -f "${MARKER}" && ! -L "${MARKER}" ]]; then
    prior_boot="$(sed -n 's/^bootstrapped_utc[[:space:]]*//p' "${MARKER}" | head -n 1 | tr -d '\r')"
    current_stamp="$(detect_installed_version)"
    # Idempotent when already at target version: leave marker bytes unchanged.
    if [[ "${current_stamp}" == "${OS_VERSION}" ]]; then
      marker_needs_write=0
      record_preserved "${MARKER_REL}"
      action "preserve ${MARKER_REL} (already ${OS_VERSION})"
    fi
  fi
  if [[ "${marker_needs_write}" -eq 1 ]]; then
    assert_safe_leaf_file "${MARKER}"
    action "upgrade update ${MARKER_REL} (${INSTALLED_VERSION} -> ${OS_VERSION})"
    if [[ "${DRY_RUN}" -eq 0 ]]; then
      safe_mkdir_parent "${MARKER}"
      if [[ -z "${prior_boot}" ]]; then
        prior_boot="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
      fi
      write_version_marker "${prior_boot}" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    fi
    record_updated "${MARKER_REL}"
    record_install "${MARKER} (version stamp)"
  fi
else
  # Fresh install marker behavior (unchanged semantics)
  if [[ -e "${MARKER}" || -L "${MARKER}" ]]; then
    if [[ -L "${MARKER}" ]]; then
      die "refusing to write through symlinked destination: ${MARKER}"
    fi
    if [[ "${FORCE}" -ne 1 ]]; then
      record_skip "${MARKER} (exists)"
    else
      assert_safe_leaf_file "${MARKER}"
      action "overwrite ${MARKER}"
      if [[ "${DRY_RUN}" -eq 0 ]]; then
        safe_mkdir_parent "${MARKER}"
        write_version_marker "$(date -u +%Y-%m-%dT%H:%M:%SZ)" ""
      fi
      record_install "${MARKER} (overwritten)"
    fi
  else
    action "write ${MARKER}"
    if [[ "${DRY_RUN}" -eq 0 ]]; then
      safe_mkdir_parent "${MARKER}"
      write_version_marker "$(date -u +%Y-%m-%dT%H:%M:%SZ)" ""
    fi
    record_install "${MARKER}"
  fi
fi

# --- Report ------------------------------------------------------------------

echo ""
if [[ "${UPGRADE}" -eq 1 ]]; then
  echo "======== Production OS upgrade report ========"
else
  echo "======== Production OS bootstrap report ========"
fi
echo "os_root:     ${OS_ABS}"
echo "os_version:  ${OS_VERSION}"
echo "target:      ${TARGET_ABS}"
echo "dry_run:     ${DRY_RUN}"
echo "force:       ${FORCE}"
echo "upgrade:     ${UPGRADE}"
if [[ "${UPGRADE}" -eq 1 ]]; then
  echo "detected:    ${INSTALLED_VERSION}"
  echo "target_ver:  ${OS_VERSION}"
fi
echo ""
echo "Configuration provenance:"
echo "  game-name:     ${GAME_NAME_STATUS}"
echo "  unity-version: ${UNITY_VERSION_STATUS}"
echo "  primary-scene: ${PRIMARY_SCENE_STATUS}"
echo ""
echo "Verified:"
if ((${#VERIFIED[@]})); then printf '  - %s\n' "${VERIFIED[@]}"; else echo "  (none)"; fi
echo ""
echo "Inferred (NEEDS_CONFIRMATION — not authoritative):"
if ((${#INFERRED[@]})); then printf '  - %s\n' "${INFERRED[@]}"; else echo "  (none)"; fi
echo ""
echo "Unknown / TODO:"
if ((${#UNKNOWN[@]})); then printf '  - %s\n' "${UNKNOWN[@]}"; else echo "  (none)"; fi
echo ""
echo "Discovered:"
for d in "${DISCOVERED[@]}"; do echo "  - ${d}"; done
echo ""
if [[ "${UPGRADE}" -eq 1 ]]; then
  echo "Would update / updated (framework-managed or --force):"
  if ((${#UPDATED[@]})); then printf '  - %s\n' "${UPDATED[@]}"; else echo "  (none)"; fi
  echo ""
  echo "Would add / added (missing templates):"
  if ((${#ADDED[@]})); then printf '  - %s\n' "${ADDED[@]}"; else echo "  (none)"; fi
  echo ""
  echo "Preserved / skipped (project-owned):"
  if ((${#PRESERVED[@]})); then printf '  - %s\n' "${PRESERVED[@]}"; else echo "  (none)"; fi
  echo ""
  echo "Upgrade summary: ${INSTALLED_VERSION} -> ${OS_VERSION} | updated=${#UPDATED[@]} added=${#ADDED[@]} preserved=${#PRESERVED[@]}"
else
  echo "Installed / would install:"
  if ((${#INSTALLED[@]})); then printf '  - %s\n' "${INSTALLED[@]}"; else echo "  (none)"; fi
  echo ""
  echo "Skipped:"
  if ((${#SKIPPED[@]})); then printf '  - %s\n' "${SKIPPED[@]}"; else echo "  (none)"; fi
fi
echo ""
echo "Next steps:"
echo "  1. Confirm NEEDS_CONFIRMATION / TODO placeholders in AGENTS.md and docs."
echo "  2. Customize .cursor/rules/unity-architecture.mdc for this game."
echo "  3. Review scripts/validate.sh; add validate.config.sh if filters needed."
echo "  4. Optional Android CI: customize .github/workflows/android-ci.yml + Assets/Editor/AndroidCiBuild.cs;"
echo "     set GitHub secrets UNITY_EMAIL and UNITY_PASSWORD (see docs/ci-android-unity6.md in Production OS)."
echo "  5. Optional: run Production OS scripts/unity-capability-detect.sh against this project (read-only)."
echo "  6. Do not commit until a human reviews the diff."
if [[ "${UPGRADE}" -eq 1 ]]; then
  echo "  7. Review updated framework-managed files; re-apply intentional local edits if any."
fi
echo "================================================"
