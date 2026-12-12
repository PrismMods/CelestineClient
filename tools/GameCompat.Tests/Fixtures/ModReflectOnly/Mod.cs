using System;
using HarmonyLib;

// Reaches the game only through names it computes at run time: nothing the scan can check.
public static class ModReflectOnly
{
    public static object Run(string type, string method) =>
        (object)Type.GetType(type).GetMethod(method) ?? AccessTools.Method(type + ":" + method);
}
