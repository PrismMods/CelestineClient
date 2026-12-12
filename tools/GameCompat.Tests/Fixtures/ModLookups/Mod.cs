using System;
using HarmonyLib;

// The less common ways Harmony mods look game members up by name.
public static class ModLookups
{
    public static object Generic() => AccessTools.FieldRefAccess<GameTracker, float>("addedLater");
    public static object Typed() => AccessTools.FieldRefAccess<int>(typeof(GameController), "OnlyInV1");
    public static object Ctor() => AccessTools.Constructor(typeof(GameController), new[] { typeof(int).MakeByRefType() });
    public static object Walk(object o) => Traverse.Create(o).Field("a").Method("b");

    // The type and name given to Note belong to Note, not to the lookup after it.
    public static object Other(string name)
    {
        Note(typeof(GameController), "OnlyInV1");
        return AccessTools.Method(typeof(GameTracker), name);
    }

    static void Note(Type type, string text) { }
}
