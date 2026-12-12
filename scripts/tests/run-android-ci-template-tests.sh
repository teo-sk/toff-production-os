#!/usr/bin/env bash
# Lightweight checks for Unity 6000.3+ Android CI templates (no Unity / Docker required).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OS_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

PASS=0
FAIL=0
FAILED_NAMES=()

pass() { PASS=$((PASS + 1)); printf 'PASS  %s\n' "$1"; }
fail() {
  FAIL=$((FAIL + 1))
  FAILED_NAMES+=("$1")
  printf 'FAIL  %s\n' "$1"
  if [[ $# -gt 1 ]]; then printf '      %s\n' "$2"; fi
}

echo "======== android CI template tests ========"
echo "root: ${OS_ROOT}"
echo ""

WF="${OS_ROOT}/templates/.github/workflows/android-ci.yml"
CS="${OS_ROOT}/templates/unity/Editor/AndroidCiBuild.cs"
DOC="${OS_ROOT}/docs/ci-android-unity6.md"
SCOPE="${OS_ROOT}/docs/v0.4-scope.md"

if [[ -f "${WF}" ]]; then pass "workflow_template_exists"; else fail "workflow_template_exists" "missing ${WF}"; fi
if [[ -f "${CS}" ]]; then pass "csharp_template_exists"; else fail "csharp_template_exists" "missing ${CS}"; fi
if [[ -f "${DOC}" ]]; then pass "ci_doc_exists"; else fail "ci_doc_exists" "missing ${DOC}"; fi
if [[ -f "${SCOPE}" ]]; then pass "v04_scope_exists"; else fail "v04_scope_exists" "missing ${SCOPE}"; fi

# YAML parse (PyYAML if available; else require PyYAML-less structural smoke via python3 + safe loader fallback).
if [[ -f "${WF}" ]]; then
  if python3 - <<PY
import sys
path = "${WF}"
try:
    import yaml
except ImportError:
    # Minimal smoke: file non-empty, starts with comment or name:, contains required keys as text.
    text = open(path, encoding="utf-8").read()
    if not text.strip():
        print("empty workflow")
        sys.exit(1)
    for needle in ("UNITY_EMAIL", "UNITY_PASSWORD", "Unity.Licensing.Client", "editmode-tests", "android-debug-apk"):
        if needle not in text:
            print(f"missing {needle}")
            sys.exit(1)
    print("pyyaml_missing_structural_ok")
    sys.exit(0)

with open(path, encoding="utf-8") as f:
    data = yaml.safe_load(f)
if not isinstance(data, dict):
    print("workflow root is not a mapping")
    sys.exit(1)
if "jobs" not in data or not isinstance(data["jobs"], dict):
    print("missing jobs")
    sys.exit(1)
for job in ("editmode-tests", "android-debug-apk"):
    if job not in data["jobs"]:
        print(f"missing job {job}")
        sys.exit(1)
text = open(path, encoding="utf-8").read()
for needle in ("UNITY_EMAIL", "UNITY_PASSWORD", "Unity.Licensing.Client", "jlumbroso/free-disk-space"):
    if needle not in text:
        print(f"missing {needle}")
        sys.exit(1)
print("yaml_ok")
PY
  then
    pass "workflow_yaml_parse"
  else
    fail "workflow_yaml_parse" "YAML parse / required content check failed"
  fi
fi

# C# template safety / placeholders
if [[ -f "${CS}" ]]; then
  # Comments may mention createSymbols as a lesson-learned; forbid actual API assignments.
  if grep -q 'BuildDebugApk' "${CS}" \
    && grep -q '#if UNITY_ANDROID' "${CS}" \
    && grep -q 'AndroidArchitecture.ARM64' "${CS}" \
    && grep -q 'namespace MyGame.Editor' "${CS}" \
    && ! grep -E 'Android\.createSymbols\s*=' "${CS}" \
    && ! grep -E 'AndroidCreateSymbols\s*=' "${CS}"; then
    pass "csharp_guards_and_placeholders"
  else
    fail "csharp_guards_and_placeholders" "missing UNITY_ANDROID guard/placeholders, or unconditional createSymbols assignment"
  fi
  if grep -q 'shadow' "${CS}" && grep -q 'UnityEditor.Editor' "${CS}"; then
    pass "csharp_namespace_gotcha_noted"
  else
    fail "csharp_namespace_gotcha_noted" "missing namespace collision note"
  fi
fi

# Docs mention two-secret setup and deferred orchestrator
if [[ -f "${DOC}" ]]; then
  if grep -q 'UNITY_EMAIL' "${DOC}" && grep -q 'UNITY_PASSWORD' "${DOC}" \
    && grep -q 'Unity.Licensing.Client' "${DOC}" \
    && grep -q 'TimeStamp validation failed' "${DOC}"; then
    pass "ci_doc_secrets_and_ulf_rationale"
  else
    fail "ci_doc_secrets_and_ulf_rationale" "doc missing required licensing guidance"
  fi
fi

if [[ -f "${SCOPE}" ]]; then
  if grep -qi 'orchestrator' "${SCOPE}" && grep -qi 'paused\|deferred indefinitely' "${SCOPE}" \
    && grep -q 'bootstrap --upgrade' "${SCOPE}"; then
    pass "v04_scope_locked_items"
  else
    fail "v04_scope_locked_items" "scope doc missing upgrade / orchestrator pause"
  fi
fi

# VERSION is cut to 0.4.0 together with bootstrap --upgrade
VER="$(tr -d '[:space:]' < "${OS_ROOT}/VERSION")"
if [[ "${VER}" == "0.4.0" ]]; then
  pass "version_0_4_0"
else
  fail "version_0_4_0" "expected VERSION=0.4.0, got ${VER}"
fi
if grep -q -- '--upgrade' "${OS_ROOT}/bootstrap/bootstrap.sh" \
  && "${OS_ROOT}/bootstrap/bootstrap.sh" --help 2>/dev/null | grep -q -- '--upgrade'; then
  pass "bootstrap_upgrade_documented"
else
  fail "bootstrap_upgrade_documented" "bootstrap missing --upgrade"
fi

# Workflow must stay on Licensing.Client (not legacy UNITY_LICENSE secret wiring)
if [[ -f "${WF}" ]]; then
  if grep -q 'Unity.Licensing.Client' "${WF}" \
    && grep -q 'secrets.UNITY_EMAIL' "${WF}" \
    && grep -q 'secrets.UNITY_PASSWORD' "${WF}" \
    && ! grep -q 'secrets.UNITY_LICENSE' "${WF}"; then
    pass "workflow_licensing_client_not_ulf_secret"
  else
    fail "workflow_licensing_client_not_ulf_secret" "expected Licensing.Client + email/password secrets only"
  fi
fi

# Redactors must not use module-level return (SyntaxError under python3 -)
if [[ -f "${WF}" ]]; then
  if grep -q 'sys.exit(0)' "${WF}" && ! grep -E '^[[:space:]]+return[[:space:]]*$' "${WF}"; then
    pass "workflow_redactor_sys_exit"
  else
    fail "workflow_redactor_sys_exit" "redactor should use sys.exit(0), not bare return"
  fi
fi

# Edit Mode XML gate must require Passed + consistent integer counts
if [[ -f "${WF}" ]]; then
  if grep -q 'attr_int("total")' "${WF}" \
    && grep -q 'result != "Passed"' "${WF}" \
    && grep -q 'need at least one executed passed test' "${WF}"; then
    pass "workflow_xml_gate_strict"
  else
    fail "workflow_xml_gate_strict" "XML gate missing validate.sh-parity checks"
  fi
fi

# Android logs must upload even when the APK step fails
if [[ -f "${WF}" ]]; then
  if grep -q 'name: Upload Android build logs' "${WF}" \
    && grep -A3 'name: Upload Android build logs' "${WF}" | grep -q 'if: always()'; then
    pass "workflow_android_logs_always"
  else
    fail "workflow_android_logs_always" "missing always() Android log artifact upload"
  fi
fi

# Debug entry point must force APK output and disable custom keystore
if [[ -f "${CS}" ]]; then
  if grep -q 'buildAppBundle = false' "${CS}" \
    && grep -q 'exportAsGoogleAndroidProject = false' "${CS}" \
    && grep -q 'useCustomKeystore = false' "${CS}"; then
    pass "csharp_forces_apk_debug_signing"
  else
    fail "csharp_forces_apk_debug_signing" "missing explicit APK / keystore overrides"
  fi
fi

echo ""
echo "======== summary ========"
echo "passed: ${PASS}"
echo "failed: ${FAIL}"
if ((FAIL)); then
  echo "failed tests:"
  for n in "${FAILED_NAMES[@]}"; do echo "  - ${n}"; done
  exit 1
fi
echo "all tests passed"
exit 0
