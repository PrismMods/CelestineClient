// Just enough of HarmonyLib's surface for the fixture mods to compile; the scan matches these by name.
using System;
using System.Reflection;

namespace HarmonyLib
{
    [AttributeUsage(AttributeTargets.Class | AttributeTargets.Method, AllowMultiple = true)]
    public class HarmonyPatch : Attribute
    {
        public HarmonyPatch(Type type) { }
        public HarmonyPatch(string methodName) { }
        public HarmonyPatch(Type type, string methodName) { }
        public HarmonyPatch(Type type, string methodName, Type[] argumentTypes) { }
    }

    public static class AccessTools
    {
        public static MethodInfo Method(Type type, string name, Type[] parameters = null, Type[] generics = null) => null;
        public static MethodInfo Method(string typeColonName, Type[] parameters = null, Type[] generics = null) => null;
        public static FieldInfo Field(Type type, string name) => null;
    }
}
