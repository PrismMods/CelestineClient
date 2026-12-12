using System.Reflection.PortableExecutable;
using System.Text.RegularExpressions;
using Mono.Cecil;
using Mono.Cecil.Cil;

/// <summary>What game code a mod uses: exact member signatures, "N:Type::Name" lookups by name, and how many
/// lookups the scan could not resolve to a constant name.</summary>
public sealed record ModUse(ISet<string> Members, int Unchecked)
{
    /// <summary>What each "X.R&lt;release&gt;.dll" adds, by release: JALib-style mods ship one per game release.</summary>
    public SortedList<int, ModUse> PerRelease { get; init; } = new();

    /// <summary>The <see cref="Members"/> only named in Harmony patches and lookups: a mod can do without one.</summary>
    public ISet<string> ByName { get; init; } = new HashSet<string>();

    /// <summary>The code it is compiled against, with what it only names counted unchecked.</summary>
    public ModUse Compiled() => new(Members.Except(ByName).ToHashSet(StringComparer.Ordinal), Unchecked + ByName.Count(Members.Contains));

    /// <summary>What runs on a game of <paramref name="release"/>: the mod loads the highest R&lt;n&gt; not above it, or
    /// the lowest on an older game.</summary>
    public ModUse On(int release)
    {
        if (PerRelease.Count == 0) return this;
        var n = PerRelease.Keys.Where(k => k <= release).DefaultIfEmpty(PerRelease.Keys[0]).Max();
        var own = PerRelease[n];
        bool Compiles(string m) => Members.Contains(m) && !ByName.Contains(m) || own.Members.Contains(m) && !own.ByName.Contains(m);
        return new ModUse(Members.Union(own.Members).ToHashSet(StringComparer.Ordinal), Unchecked + own.Unchecked)
            { ByName = ByName.Union(own.ByName).Where(m => !Compiles(m)).ToHashSet(StringComparer.Ordinal) };
    }
}

public static class Scan
{
    /// <summary>Reads every DLL with Cecil (never loads it). Uses outside the index's types are ignored.</summary>
    /// <exception cref="InvalidDataException">None of <paramref name="dllPaths"/> is a .NET assembly.</exception>
    public static ModUse Mod(IEnumerable<string> dllPaths, GameIndex idx)
    {
        var all = dllPaths.ToList();
        static int? ReleaseOf(string path) =>
            Regex.Match(Path.GetFileName(path), @"\.R(\d{1,6})\.dll$", RegexOptions.IgnoreCase) is { Success: true } m ? int.Parse(m.Groups[1].Value) : null;

        var (common, read) = Read(all.Where(p => ReleaseOf(p) is null), idx);
        var perRelease = new SortedList<int, ModUse>();
        foreach (var g in all.Where(p => ReleaseOf(p) is not null).GroupBy(p => ReleaseOf(p)!.Value))
        {
            var (own, n) = Read(g, idx);
            read += n;
            perRelease[g.Key] = own;
        }
        if (read == 0) throw new InvalidDataException("no .NET assembly among: " + string.Join(", ", all));
        return common with { PerRelease = perRelease };
    }

    /// <summary>The uses in <paramref name="dllPaths"/>, and how many of them could be read.</summary>
    static (ModUse Use, int Read) Read(IEnumerable<string> dllPaths, GameIndex idx)
    {
        var uses = new HashSet<string>(StringComparer.Ordinal);
        var reflected = new HashSet<string>(StringComparer.Ordinal); // by name: Harmony targets and lookups
        int unchecked_ = 0, read = 0;
        foreach (var path in dllPaths)
        {
            // Kept apart until the whole DLL is read: Cecil finds some damage only when it gets there.
            HashSet<string> dllUses = new(StringComparer.Ordinal), dllReflected = new(StringComparer.Ordinal);
            var dllUnchecked = 0;
            try
            {
                using var asm = AssemblyDefinition.ReadAssembly(path, new ReaderParameters { MetadataResolver = new LenientResolver() });
                foreach (var module in asm.Modules) dllUnchecked += ReadModule(module, dllUses, dllReflected);
            }
            catch (Exception e) // whatever Cecil throws: a native library is fine to skip, a damaged DLL is one thing unchecked
            {
                if (IsNative(path)) continue;
                unchecked_++;
                Console.Error.WriteLine($"couldn't read {Path.GetFileName(path)}: {e.GetType().Name}: {e.Message}");
                continue;
            }
            read++;
            uses.UnionWith(dllUses);
            reflected.UnionWith(dllReflected);
            unchecked_ += dllUnchecked;
        }
        uses.RemoveWhere(u => !idx.HasType(TypeOf(u)));
        // Reflection and Harmony also find members a base type declares; the index lists each member on its own
        // type only, so a by-name use no build has is counted unchecked rather than missing.
        // ponytail: no base-type walk; index base types if inherited lookups turn out common.
        var byName = new HashSet<string>(StringComparer.Ordinal);
        foreach (var r in reflected.Where(r => idx.HasType(TypeOf(r))))
            if (!idx.HasAnywhere(r)) unchecked_++;
            else if (uses.Add(r)) byName.Add(r);
        return (new ModUse(uses, unchecked_) { ByName = byName }, read);
    }

    static bool IsNative(string path)
    {
        try
        {
            using var pe = new PEReader(File.OpenRead(path));
            return pe.PEHeaders.PEHeader is { CorHeaderTableDirectory.Size: 0 };
        }
        catch (Exception) { return false; }
    }

    static int ReadModule(ModuleDefinition module, HashSet<string> uses, HashSet<string> reflected)
    {
        var unresolved = 0;
        foreach (var t in module.GetTypeReferences()) uses.Add(Signatures.Type(t));
        // Members of the mod's own types (a generic or compiler-generated type it instantiates) aren't game code,
        // even when a game type has the same generated name, such as <>f__AnonymousType0`2.
        foreach (var m in module.GetMemberReferences().Where(m => m.DeclaringType.GetElementType().Scope != module))
            uses.Add(Of(m));
        foreach (var t in module.GetTypes())
        {
            foreach (var target in HarmonyTargets(t)) reflected.Add(target);
            foreach (var method in t.Methods.Where(m => m.HasBody))
                unresolved += Lookups(method.Body.Instructions, reflected);
        }
        return unresolved;
    }

    // ponytail: members of generic game types are checked by name only; ADOFAI's game types are rarely generic.
    static string Of(MemberReference m) => m.DeclaringType is GenericInstanceType g
        ? $"N:{g.ElementType.FullName}::{m.Name}"
        : m switch
        {
            GenericInstanceMethod gm => Method(gm.ElementMethod),
            MethodReference mr => Method(mr),
            FieldReference f => Signatures.Field(f),
            _ => $"N:{m.DeclaringType.FullName}::{m.Name}",
        };

    // A generic method's parameters read !!0 in a mod's reference but T in the game's definition: match it by name.
    static string Method(MethodReference m) => m.HasGenericParameters || m.Parameters.Any(p => p.ParameterType.ContainsGenericParameter)
        ? $"N:{m.DeclaringType.FullName}::{m.Name}"
        : Signatures.Method(m);

    static string TypeOf(string use)
    {
        var body = use[2..];
        var sep = body.IndexOf("::", StringComparison.Ordinal);
        return sep < 0 ? body : body[..sep];
    }

    static bool IsHarmonyPatch(CustomAttribute a) =>
        a.AttributeType.Name == "HarmonyPatch" && a.AttributeType.Namespace is "HarmonyLib" or "Harmony";

    /// <summary>[HarmonyPatch] targets on a patch class, merging the class's attributes with each method's.</summary>
    static IEnumerable<string> HarmonyTargets(TypeDefinition t)
    {
        var onClass = t.CustomAttributes.Where(IsHarmonyPatch).ToList();
        var onMethods = t.Methods.Select(m => m.CustomAttributes.Where(IsHarmonyPatch).ToList()).Where(l => l.Count > 0).ToList();
        if (onClass.Count == 0 && onMethods.Count == 0) yield break;
        foreach (var attrs in onMethods.Count > 0 ? onMethods.Select(l => onClass.Concat(l)) : new[] { onClass.AsEnumerable() })
        {
            TypeReference? type = null; string? name = null; TypeReference[]? args = null; var kind = 0;
            foreach (var arg in attrs.SelectMany(a => a.ConstructorArguments))
                switch (arg.Value)
                {
                    case TypeReference tr: type = tr; break;
                    case string s: name = s; break;
                    case CustomAttributeArgument[] arr when arr.All(x => x.Value is TypeReference):
                        args = arr.Select(x => (TypeReference)x.Value).ToArray(); break;
                    case int k when arg.Type.Name == "MethodType": kind = k; break;
                }
            if (type is null) continue;
            // HarmonyLib.MethodType: Getter = 1, Setter = 2, Constructor = 3.
            if (kind == 3) { name = ".ctor"; }
            else if (name is not null && kind is 1 or 2) { name = (kind == 1 ? "get_" : "set_") + name; }
            yield return name is null ? Signatures.Type(type)
                : args is null ? $"N:{type.FullName}::{name}"
                : $"M:{type.FullName}::{name}({string.Join(",", args.Select(a => a.FullName))})";
        }
    }

    static readonly HashSet<string> LookupNames = new(StringComparer.Ordinal)
    {
        "Method", "DeclaredMethod", "Field", "DeclaredField", "Property", "DeclaredProperty", "PropertyGetter",
        "PropertySetter", "GetMethod", "GetField", "GetProperty", "Constructor", "DeclaredConstructor",
        "FieldRefAccess", "StaticFieldRefAccess", "StructFieldRefAccess",
    };

    /// <summary>Adds each by-name game lookup (AccessTools' methods, fields, properties, constructors and field refs;
    /// Type.GetMethod/GetField/GetProperty) whose type and name are constants; returns how many lookups were not.</summary>
    static int Lookups(IList<Instruction> code, HashSet<string> uses)
    {
        var unresolved = 0;
        for (var k = 0; k < code.Count; k++)
        {
            if (code[k].Operand is not MethodReference call) continue;
            var owner = call.DeclaringType.FullName;
            // ponytail: a Traverse's type is only known at run time, so each step counts as unchecked.
            if (owner is "HarmonyLib.Traverse" or "Harmony.Traverse" && call.Name is "Field" or "Property" or "Method"
                && call.Parameters.Count > 0 && call.Parameters[0].ParameterType.FullName == "System.String") { unresolved++; continue; }
            if (!LookupNames.Contains(call.Name)) continue;
            var accessTools = owner is "HarmonyLib.AccessTools" or "Harmony.AccessTools";
            if (!accessTools && owner != "System.Type") continue;

            var fieldRef = call.Name.EndsWith("FieldRefAccess", StringComparison.Ordinal);
            // Field refs made from a FieldInfo: the lookup that found it is counted on its own.
            if (fieldRef && call.Parameters.All(p => p.ParameterType.FullName != "System.String")) continue;

            var (type, name) = ConstantTarget(code, k, accessTools, call);
            if (type is null || name is null) { unresolved++; continue; }
            uses.Add(call.Name switch
            {
                "Field" or "DeclaredField" or "GetField" => $"F:{type}::{name}",
                _ when fieldRef => $"F:{type}::{name}",
                "PropertySetter" => $"N:{type}::set_{name}",
                "Property" or "DeclaredProperty" or "PropertyGetter" or "GetProperty" => $"N:{type}::get_{name}",
                _ => $"N:{type}::{name}",
            });
        }
        return unresolved;
    }

    /// <summary>The (type, member name) of the lookup call at <paramref name="k"/>: either
    /// <c>ldtoken T; call GetTypeFromHandle; ldstr "Name"</c>, AccessTools' <c>ldstr "Type:Name"</c>,
    /// <c>FieldRefAccess&lt;T, F&gt;("name")</c>, or a constructor's <c>ldtoken T; call GetTypeFromHandle</c>.</summary>
    static (string? Type, string? Name) ConstantTarget(IList<Instruction> code, int k, bool accessTools, MethodReference call)
    {
        var ctor = call.Name is "Constructor" or "DeclaredConstructor";
        string? ctorType = null;
        for (var j = k - 1; j >= 0 && j >= k - 20; j--)
        {
            // Any other call ends this one's arguments, unless it builds one of them (a Type or a Type[]).
            if (code[j].Operand is MethodReference other && other.Name != "GetTypeFromHandle"
                && !(other.ReturnType.FullName == "System.Type" || other.Name == "Empty")) break;
            if (ctor)
            {
                // The type comes first, so it is the furthest one back; the parameter types follow it.
                if (code[j].OpCode == OpCodes.Ldtoken && code[j].Operand is TypeReference ct) ctorType = ct.FullName;
                continue;
            }
            if (code[j].OpCode != OpCodes.Ldstr) continue;
            var s = (string)code[j].Operand;
            if (j >= 2 && code[j - 1].Operand is MethodReference { Name: "GetTypeFromHandle" } && code[j - 2].Operand is TypeReference t)
                return (t.FullName, s);
            if (accessTools && s.IndexOf(':') is var c and > 0)
                return (s[..c].Replace('+', '/'), s[(c + 1)..]);
            if (call is GenericInstanceMethod { GenericArguments.Count: 2 } g && g.Name.EndsWith("FieldRefAccess", StringComparison.Ordinal))
                return (g.GenericArguments[0].GetElementType().FullName, s);
            break;
        }
        return ctor && ctorType is not null ? (ctorType, ".ctor") : (null, null);
    }
}

/// <summary>Reads attribute enums whose assembly isn't here (0Harmony, UnityModManager: mods don't ship them).</summary>
sealed class LenientResolver : MetadataResolver
{
    public LenientResolver() : base(new DefaultAssemblyResolver()) { }

    public override TypeDefinition Resolve(TypeReference type)
    {
        try { if (base.Resolve(type) is { } t) return t; }
        catch (AssemblyResolutionException) { }
        // ponytail: assumes an int enum (Harmony's and UMM's are); a byte/long enum would misread the attribute.
        var e = new TypeDefinition(type.Namespace, type.Name, TypeAttributes.Public | TypeAttributes.Sealed,
            new TypeReference("System", "Enum", type.Module, type.Module.TypeSystem.CoreLibrary));
        e.Fields.Add(new FieldDefinition("value__", FieldAttributes.Public, type.Module.TypeSystem.Int32));
        return e;
    }
}
