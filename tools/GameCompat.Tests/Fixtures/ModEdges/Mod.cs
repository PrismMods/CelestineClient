using HarmonyLib;

// A call to a generic game method, and a by-name lookup of a field the named type only inherits.
public static class ModEdges
{
    public static object Run(GameItem p) => GameGeneric.Make(p) ?? (object)AccessTools.Field(typeof(GameItem), "baseField");
}
