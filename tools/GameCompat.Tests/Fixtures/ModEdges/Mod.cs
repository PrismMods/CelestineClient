using HarmonyLib;

// A call to a generic game method, and a by-name lookup of a field the named type only inherits.
public static class ModEdges
{
    // The compiler names this <>f__AnonymousType0`2, like the game's own anonymous type: it is the mod's, not the game's.
    public static int Anon() => new { level = 1, meta = 2 }.meta;

    public static object Run(GameItem p) => GameGeneric.Make(p) ?? (object)AccessTools.Field(typeof(GameItem), "baseField");
}
