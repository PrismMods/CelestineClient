using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using Newtonsoft.Json;
using UnityEngine;
using UnityModManagerNet;

namespace CelestineClientLink;

/// <summary>
/// Celestine Client's link into Unity Mod Manager: what Celestine does for the client, in this mod's folder.
/// mods-off.json lists the mods that are off (UMM's Enabled); it follows UMM, and an edit of it by the client is
/// switched as UMM's own window would, also one made while the game was closed. switches.json says per mod whether it
/// is on and whether flipping it applies now; it is there only while the game runs. It keeps out of UMM's window: once
/// every mod has loaded it leaves UMM's list of mods, so players see only their own, and runs from an object of its own.
/// </summary>
static class Main
{
    static UnityModManager.ModEntry _self = null!;
    static string _offPath = "", _switchesPath = "";
    static DateTime? _offSeen; // mods-off.json's write time when last read or written here
    static string? _off, _switches; // what each file holds
    static float _next;

    static bool Load(UnityModManager.ModEntry entry)
    {
        // Celestine speaks this itself.
        if (AppDomain.CurrentDomain.GetAssemblies().Any(a => a.GetName().Name == "Celestine.Core")) return true;
        _self = entry;
        _offPath = Path.Combine(entry.Path, "mods-off.json");
        _switchesPath = Path.Combine(entry.Path, "switches.json");
        File.Delete(_switchesPath); // left by a run that crashed
        Application.quitting += () => File.Delete(_switchesPath);
        var host = new GameObject("CelestineClientLink") { hideFlags = HideFlags.HideInHierarchy };
        UnityEngine.Object.DontDestroyOnLoad(host);
        host.AddComponent<Ticker>();
        return true;
    }

    // UMM calls a mod's OnUpdate only while it lists the mod, so this follows the client from its own Update.
    sealed class Ticker : MonoBehaviour
    {
        void Update()
        {
            if (Time.unscaledTime < _next) return;
            _next = Time.unscaledTime + 1;
            // Not while UMM loads mods: its loop goes through the list. Frames start once every mod has loaded.
            UnityModManager.modEntries.Remove(_self);
            try { Tick(); }
            catch (Exception e) { _self.Logger.LogException("following Celestine Client; stopped", e); enabled = false; }
        }
    }

    // Once a second, from the first frame after every mod has loaded.
    static void Tick()
    {
        var mods = UnityModManager.modEntries.Where(m => m != _self).ToList();
        var t = File.Exists(_offPath) ? File.GetLastWriteTimeUtc(_offPath) : (DateTime?)null;
        if (t != null && t != _offSeen && Read() is { } off)
            foreach (var m in mods)
                if (off.Contains(m.Info.Id) == m.Enabled && Live(m)) Switch(m, !m.Enabled);
        _off = Write(_offPath, _off, JsonConvert.SerializeObject(mods.Where(m => !m.Enabled).Select(m => m.Info.Id).OrderBy(i => i, StringComparer.Ordinal), Formatting.Indented));
        _offSeen = File.GetLastWriteTimeUtc(_offPath);
        _switches = Write(_switchesPath, _switches, JsonConvert.SerializeObject(new
        {
            mods = mods.Select(m => new { id = m.Info.Id, on = m.Enabled, live = Live(m) }),
        }, Formatting.Indented));
    }

    // A half-written or broken list asks for nothing.
    static HashSet<string>? Read()
    {
        try { return new HashSet<string>(JsonConvert.DeserializeObject<string[]>(File.ReadAllText(_offPath)) ?? new string[0], StringComparer.OrdinalIgnoreCase); }
        catch (Exception) { return null; }
    }

    // As UMM's window: a mod with OnToggle switches either way now; one not loaded (off since launch) loads.
    static bool Live(UnityModManager.ModEntry m) => m.Toggleable || !m.Loaded;

    static void Switch(UnityModManager.ModEntry m, bool on)
    {
        _self.Logger.Log($"Celestine Client switches {m.Info.Id} {(on ? "on" : "off")}");
        m.Enabled = on;
        if (m.Toggleable || on && !m.Loaded) m.Active = on;
    }

    // Writes <text> unless the file holds it already; what the file holds now.
    static string Write(string path, string? had, string text)
    {
        if (text == had && File.Exists(path)) return text;
        var tmp = path + ".tmp";
        File.WriteAllText(tmp, text);
        if (File.Exists(path)) File.Replace(tmp, path, null);
        else File.Move(tmp, path);
        return text;
    }
}
