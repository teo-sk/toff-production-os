# Unity 6000.3+ Android CI (GitHub Actions)

Game-agnostic templates for headless **Edit Mode** tests and a **Development Android debug APK** on Unity **6000.3+**.

| Template | Installs to (bootstrap) |
|---|---|
| [`templates/.github/workflows/android-ci.yml`](../templates/.github/workflows/android-ci.yml) | `.github/workflows/android-ci.yml` |
| [`templates/unity/Editor/AndroidCiBuild.cs`](../templates/unity/Editor/AndroidCiBuild.cs) | `Assets/Editor/AndroidCiBuild.cs` |

Verification level for the licensing/Docker pattern: **proven** on Unity 6000.3 Personal with Hub 4.x-style licensing (no working `.ulf`). Treat pins and runner disk behavior as **version-sensitive** — re-verify when upgrading Unity or `unityci/editor` tags.

## Why not `UNITY_LICENSE` / `.ulf`?

On Unity **6000.3** with Unity Hub **4.x** Personal:

- Hub no longer reliably generates working `.ulf` license files for CI.
- GameCI v4 `-manualLicenseFile` commonly fails with **`Code 400: TimeStamp validation failed`**.

This template therefore activates **inside** the `unityci/editor` container with:

```text
/opt/unity/Editor/Data/Resources/Licensing/Client/Unity.Licensing.Client \
  --activate-all --include-personal \
  --username "$UNITY_EMAIL" \
  --password "$UNITY_PASSWORD"
```

**Secrets required (only these two):**

| Secret | Purpose |
|---|---|
| `UNITY_EMAIL` | Unity ID email |
| `UNITY_PASSWORD` | Unity ID password |

Do **not** commit credentials. The workflow pre-checks that both secrets exist and redacts them from activation logs.

## Jobs

### 1. Edit Mode tests (`editmode-tests`)

- Image: `unityci/editor:ubuntu-${UNITY_VERSION}-base-3` (no Android module).
- Disk: `jlumbroso/free-disk-space` + `Library` cache.
- Activates via `Unity.Licensing.Client` (retries; sanitized logs).
- Runs UTF Edit Mode (`-runTests -testPlatform editmode`), verifies XML summary, uploads `artifacts/editmode/`.
- `HOST_UID` / `HOST_GID` `chown` trap so `Library` / artifacts stay runner-owned for cache.

### 2. Android debug APK (`android-debug-apk`, needs Edit Mode)

- Aggressive cleanup (`tool-cache` / large packages / Docker prune) **before** pulling `unityci/editor:ubuntu-${UNITY_VERSION}-android-3`.
- Free-space gate (~18 GiB configurable via `ANDROID_MIN_FREE_GIB`).
- Periodic disk-space watchdog during the build.
- Same licensing adapter; `-buildTarget Android` + `-executeMethod` → `AndroidCiBuild.BuildDebugApk`.
- Verifies non-empty APK; uploads artifact (**14-day** retention); `chown` trap; `Library` cache.

## Parameters (workflow `env`)

| Variable | Default | Notes |
|---|---|---|
| `UNITY_VERSION` | _(empty)_ | If empty, read `m_EditorVersion` from `ProjectSettings/ProjectVersion.txt` |
| `EXECUTE_METHOD` | `MyGame.Editor.AndroidCiBuild.BuildDebugApk` | Must match your C# namespace + type + method |
| `APK_NAME` | `mygame-debug.apk` | Output / artifact filename |
| `APK_OUTPUT_DIR` | `Builds/Android` | Relative to project root |
| `ANDROID_MIN_FREE_GIB` | `18` | Gate before `android-3` pull |

Replace `MyGame` / `mygame` with your game placeholders (e.g. `com.example.mygame` only where an application id is required — this template does not hardcode store IDs).

## Headless build script notes

`AndroidCiBuild.BuildDebugApk()`:

- Builds a **Development** APK from **enabled** `EditorBuildSettings.scenes`.
- Forces **ARM64** + **IL2CPP**.
- Logs `result`, `totalErrors`, `totalSize`, `totalTime`; exits non-zero on failure.
- Reads output path from `ANDROID_CI_APK_PATH` when set by CI.

**Compile safety:** Android-module APIs are under `#if UNITY_ANDROID` so the script still compiles on `base-3` Edit Mode images. The APK job passes `-buildTarget Android` so the real implementation is compiled on `android-3`.

**Namespace collision:** a C# namespace ending in `.Editor` can shadow `UnityEditor.Editor`. See the comment at the top of `AndroidCiBuild.cs`.

## Adopting in a Unity project

1. From Production OS:  
   `./bootstrap/bootstrap.sh --dry-run /absolute/path/to/your-unity-game`  
   then install (default skips existing files):  
   `./bootstrap/bootstrap.sh /absolute/path/to/your-unity-game`
2. Or copy the two template files manually into the paths above.
3. Set GitHub Actions secrets `UNITY_EMAIL` and `UNITY_PASSWORD`.
4. Edit workflow `env` (`EXECUTE_METHOD`, `APK_NAME`) and rename the C# namespace to match.
5. Ensure at least one scene is enabled in **File → Build Settings**.
6. Open a PR and confirm Edit Mode + APK jobs on `ubuntu-latest`.

Bootstrap does **not** create remotes, set secrets, or commit for you.

## Runner disk-space realities (`ubuntu-latest`)

The Android editor image is large. Expect to need:

- Aggressive pre-pull cleanup (hosted tool caches, unused Docker images).
- A free-space gate before `docker pull …-android-3`.
- Ownership fixes after container root writes into the workspace (otherwise cache restore/save fails).

If the gate fails, free more space or use a larger runner — do not disable the gate silently.

## Related

- [v0.4-scope.md](v0.4-scope.md) — locked v0.4 deliverables  
- [validation-strategy.md](validation-strategy.md) — PASS / FAIL / BLOCKED / UNVERIFIED  
- [tooling.md](tooling.md) — stack overview  
- [unity-tooling.md](unity-tooling.md) — Editor automation contract (optional; CI here is batchmode Docker, not MCP)  
