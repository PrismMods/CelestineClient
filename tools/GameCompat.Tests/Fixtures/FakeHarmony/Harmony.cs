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
        public static ConstructorInfo Constructor(Type type, Type[] parameters = null, bool searchForStatic = false) => null;
        public static Func<T, F> FieldRefAccess<T, F>(string fieldName) => null;
        public static Func<object, F> FieldRefAccess<F>(Type type, string fieldName) => null;
        public static Func<F> StaticFieldRefAccess<T, F>(string fieldName) => null;
    }

    public class Traverse
    {
        public static Traverse Create(object root) => null;
        public Traverse Field(string name) => null;
        public Traverse Method(string name, params object[] arguments) => null;
    }
}
