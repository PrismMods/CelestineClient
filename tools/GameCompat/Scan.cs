using Mono.Cecil;
using Mono.Cecil.Cil;

/// <summary>What game code a mod uses: exact member signatures, "N:Type::Name" lookups by name, and how many
/// lookups the scan could not resolve to a constant name.</summary>
public sealed record ModUse(ISet<string> Members, int Unchecked);

public static class Scan
{
    /// <summary>Reads every DLL with Cecil (never loads it). Uses outside the index's types are ignored.</summary>
    /// <exception cref="InvalidDataException">None of <paramref name="dllPaths"/> is a .NET assembly.</exception>
    public static ModUse Mod(IEnumerable<string> dllPaths, GameIndex idx)
    {
        var uses = new HashSet<string>(StringComparer.Ordinal);
        var reflected = new HashSet<string>(StringComparer.Ordinal); // by name: Harmony targets and lookups
        int unchecked_ = 0, read = 0;
        foreach (var path in dllPaths)
        {
            AssemblyDefinition asm;
            try { asm = AssemblyDefinition.ReadAssembly(path, new ReaderParameters { MetadataResolver = new LenientResolver() }); }
            catch (BadImageFormatException) { continue; }
            read++;
            using (asm)
            foreach (var module in asm.Modules)
            {
                foreach (var t in module.GetTypeReferences()) uses.Add(Signatures.Type(t));
                // Members of the mod's own types (a generic or compiler-generated type it instantiates) aren't game code,
                // even when a game type has the same generated name, such as <>f__AnonymousType0`2.
                foreach (var m in module.GetMemberReferences().Where(m => m.DeclaringType.GetElementType().Scope != module))
                    uses.Add(Of(m));
                foreach (var t in module.GetTypes())
                {
                    foreach (var target in HarmonyTargets(t)) reflected.Add(target);
                    foreach (var method in t.Methods.Where(m => m.HasBody))
                        unchecked_ += Lookups(method.Body.Instructions, reflected);
                }
            }
        }
        if (read == 0) throw new InvalidDataException("no .NET assembly among: " + string.Join(", ", dllPaths));
        uses.RemoveWhere(u => !idx.HasType(TypeOf(u)));
        // Reflection and Harmony also find members a base type declares; the index lists each member on its own
        // type only, so a by-name use no build has is counted unchecked rather than missing.
        // ponytail: no base-type walk; index base types if inherited lookups turn out common.
        foreach (var r in reflected.Where(r => idx.HasType(TypeOf(r))))
            if (idx.HasAnywhere(r)) uses.Add(r); else unchecked_++;
        return new ModUse(uses, unchecked_);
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
        "PropertySetter", "GetMethod", "GetField", "GetProperty",
    };

    /// <summary>Adds each by-name game lookup (AccessTools.Method/Field/Property, Type.GetMethod/GetField/GetProperty)
    /// whose type and name are constants; returns how many lookups were not.</summary>
    static int Lookups(IList<Instruction> code, HashSet<string> uses)
    {
        var unresolved = 0;
        for (var k = 0; k < code.Count; k++)
        {
            if (code[k].Operand is not MethodReference call || !LookupNames.Contains(call.Name)) continue;
            var owner = call.DeclaringType.FullName;
            var accessTools = owner is "HarmonyLib.AccessTools" or "Harmony.AccessTools";
            if (!accessTools && owner != "System.Type") continue;

            var (type, name) = ConstantTarget(code, k, accessTools);
            if (type is null || name is null) { unresolved++; continue; }
            uses.Add(call.Name switch
            {
                "Field" or "DeclaredField" or "GetField" => $"F:{type}::{name}",
                "PropertySetter" => $"N:{type}::set_{name}",
                "Property" or "DeclaredProperty" or "PropertyGetter" or "GetProperty" => $"N:{type}::get_{name}",
                _ => $"N:{type}::{name}",
            });
        }
        return unresolved;
    }

    /// <summary>The (type, member name) of the lookup call at <paramref name="k"/>: either
    /// <c>ldtoken T; call GetTypeFromHandle; ldstr "Name"</c> or AccessTools' <c>ldstr "Type:Name"</c>.</summary>
    static (string? Type, string? Name) ConstantTarget(IList<Instruction> code, int k, bool accessTools)
    {
        for (var j = k - 1; j >= 0 && j >= k - 20; j--)
        {
            if (code[j].Operand is MethodReference other && LookupNames.Contains(other.Name)) break;
            if (code[j].OpCode != OpCodes.Ldstr) continue;
            var s = (string)code[j].Operand;
            if (j >= 2 && code[j - 1].Operand is MethodReference { Name: "GetTypeFromHandle" } && code[j - 2].Operand is TypeReference t)
                return (t.FullName, s);
            if (accessTools && s.IndexOf(':') is var c and > 0)
                return (s[..c].Replace('+', '/'), s[(c + 1)..]);
            break;
        }
        return (null, null);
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
