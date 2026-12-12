using HarmonyLib;

[HarmonyPatch(typeof(GameTracker), "Score", MethodType.Getter)]
public static class ScoreGetterPatch { public static void Postfix() { } }

[HarmonyPatch(typeof(GameTracker), "AddHit", MethodType.Normal)]
public static class AddHitPatch { public static void Prefix() { } }
