// A separate "0Harmony" whose enum the scan must read without having this DLL (mods don't ship it).
using System;

namespace HarmonyLib
{
    public enum MethodType { Normal, Getter, Setter, Constructor }

    [AttributeUsage(AttributeTargets.Class | AttributeTargets.Method, AllowMultiple = true)]
    public class HarmonyPatch : Attribute
    {
        public HarmonyPatch(Type type, string name, MethodType methodType) { }
    }
}
