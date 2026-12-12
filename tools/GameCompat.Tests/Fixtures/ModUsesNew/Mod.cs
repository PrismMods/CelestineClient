using HarmonyLib;

// Calls AddHit(float) (both builds) and looks up addedLater by name (V2 only).
public static class ModUsesNew
{
    public static object Run(GameTracker t)
    {
        t.AddHit(1f);
        return AccessTools.Field(typeof(GameTracker), "addedLater");
    }
}
