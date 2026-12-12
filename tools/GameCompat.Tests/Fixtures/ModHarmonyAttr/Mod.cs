using HarmonyLib;

[HarmonyPatch(typeof(GameTracker), "AddHit", new[] { typeof(float) })]
public static class AddHitPatch
{
    public static void Prefix() { }
}
