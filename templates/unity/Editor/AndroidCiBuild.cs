// TOFF Production OS — headless Android debug APK entry point (template).
//
// Install path (bootstrap default): Assets/Editor/AndroidCiBuild.cs
// Workflow -executeMethod default: MyGame.Editor.AndroidCiBuild.BuildDebugApk
//
// Customize:
//   - Replace namespace MyGame.Editor with your game root + .Editor (or another suffix).
//   - Keep EXECUTE_METHOD in .github/workflows/android-ci.yml in sync.
//
// Namespace gotcha: a namespace ending in `.Editor` can shadow `UnityEditor.Editor`
// (type name lookup resolves to Your.Namespace.Editor). Prefer fully-qualified
// `UnityEditor.Editor` / `global::UnityEditor.Editor` when you need that type, or
// avoid the `.Editor` suffix entirely (e.g. MyGame.EditorTools).
//
// Unity 6000.3 lesson: do NOT reference Android-module-only APIs
// (PlayerSettings.Android.createSymbols, UnityEditor.Android.AndroidCreateSymbols,
// PlayerSettings.Android.targetArchitectures, …) unconditionally. The Edit Mode CI
// image (unityci/editor:*-base-3) lacks the Android module; those types fail to
// compile there. Guard with #if UNITY_ANDROID (and pass -buildTarget Android on
// the android-3 job so this method is compiled in for the APK build).

using System;
using System.IO;
using System.Linq;
using UnityEditor;
using UnityEditor.Build.Reporting;
using UnityEngine;

namespace MyGame.Editor
{
    public static class AndroidCiBuild
    {
        /// <summary>
        /// Batchmode entry: Development ARM64/IL2CPP APK from enabled EditorBuildSettings scenes.
        /// Output path: env ANDROID_CI_APK_PATH, else Builds/Android/mygame-debug.apk.
        /// </summary>
        public static void BuildDebugApk()
        {
#if UNITY_ANDROID
            BuildDebugApkAndroid();
#else
            // Compiles on Editors without the Android module (e.g. unityci base-3 Edit Mode).
            Debug.LogError(
                "[AndroidCiBuild] UNITY_ANDROID is not defined. " +
                "Run with -buildTarget Android on an Editor that includes Android Build Support " +
                "(e.g. unityci/editor:*-android-3).");
            EditorApplication.Exit(1);
#endif
        }

#if UNITY_ANDROID
        static void BuildDebugApkAndroid()
        {
            var outputPath = ResolveOutputPath();
            var outputDir = Path.GetDirectoryName(outputPath);
            if (!string.IsNullOrEmpty(outputDir))
            {
                Directory.CreateDirectory(outputDir);
            }

            var scenes = EditorBuildSettings.scenes
                .Where(s => s.enabled && !string.IsNullOrEmpty(s.path))
                .Select(s => s.path)
                .ToArray();

            if (scenes.Length == 0)
            {
                Debug.LogError("[AndroidCiBuild] No enabled scenes in EditorBuildSettings.");
                EditorApplication.Exit(1);
                return;
            }

            if (EditorUserBuildSettings.activeBuildTarget != BuildTarget.Android)
            {
                var switched = EditorUserBuildSettings.SwitchActiveBuildTarget(
                    BuildTargetGroup.Android,
                    BuildTarget.Android);
                if (!switched)
                {
                    Debug.LogError("[AndroidCiBuild] Failed to switch active build target to Android.");
                    EditorApplication.Exit(1);
                    return;
                }
            }

            EditorUserBuildSettings.development = true;
            EditorUserBuildSettings.androidBuildSubtarget = MobileTextureSubtarget.Generic;
            // Force an APK (not AAB / Export Project) for this debug-only CI entry point.
            EditorUserBuildSettings.buildAppBundle = false;
            EditorUserBuildSettings.exportAsGoogleAndroidProject = false;

            PlayerSettings.SetScriptingBackend(BuildTargetGroup.Android, ScriptingImplementation.IL2CPP);

            // ARM64 only. Do not set PlayerSettings.Android.createSymbols /
            // AndroidCreateSymbols here — keep this file compiling on base-3 via #if UNITY_ANDROID.
            PlayerSettings.Android.targetArchitectures = AndroidArchitecture.ARM64;
            // Debug CI must not require a custom keystore (workflow supplies no signing secrets).
            PlayerSettings.Android.useCustomKeystore = false;

            var options = new BuildPlayerOptions
            {
                scenes = scenes,
                locationPathName = outputPath,
                target = BuildTarget.Android,
                targetGroup = BuildTargetGroup.Android,
                options = BuildOptions.Development,
            };

            Debug.Log($"[AndroidCiBuild] Building Development APK → {outputPath}");
            Debug.Log($"[AndroidCiBuild] Scenes: {string.Join(", ", scenes)}");

            var report = BuildPipeline.BuildPlayer(options);
            var summary = report.summary;

            Debug.Log(
                "[AndroidCiBuild] Build summary: " +
                $"result={summary.result}, " +
                $"totalErrors={summary.totalErrors}, " +
                $"totalSize={summary.totalSize}, " +
                $"totalTime={summary.totalTime}");

            if (summary.result != BuildResult.Succeeded || summary.totalErrors > 0)
            {
                Debug.LogError($"[AndroidCiBuild] Build failed: {summary.result}");
                EditorApplication.Exit(1);
                return;
            }

            if (!File.Exists(outputPath) || new FileInfo(outputPath).Length <= 0)
            {
                Debug.LogError($"[AndroidCiBuild] APK missing or empty at {outputPath}");
                EditorApplication.Exit(1);
                return;
            }

            Debug.Log($"[AndroidCiBuild] Success: {outputPath} ({new FileInfo(outputPath).Length} bytes)");
            EditorApplication.Exit(0);
        }
#endif

        static string ResolveOutputPath()
        {
            var fromEnv = Environment.GetEnvironmentVariable("ANDROID_CI_APK_PATH");
            if (!string.IsNullOrWhiteSpace(fromEnv))
            {
                return fromEnv.Trim();
            }

            // Fallback matches workflow defaults (mygame-debug.apk).
            return Path.Combine("Builds", "Android", "mygame-debug.apk");
        }
    }
}
