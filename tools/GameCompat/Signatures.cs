using Mono.Cecil;

/// <summary>The member signatures the index and the scan share (one format, see the plan's "Pinned formats").</summary>
public static class Signatures
{
    public static string Type(TypeReference t) => "T:" + t.FullName;

    public static string Method(MethodReference m) =>
        $"M:{m.DeclaringType.FullName}::{m.Name}({string.Join(",", m.Parameters.Select(p => p.ParameterType.FullName))})";

    public static string Field(FieldReference f) => $"F:{f.DeclaringType.FullName}::{f.Name}";

    /// <summary>Every type, method and field the assembly defines, public or not (properties and events via accessors).</summary>
    public static IEnumerable<string> Of(AssemblyDefinition a)
    {
        foreach (var module in a.Modules)
        foreach (var t in AllTypes(module.Types))
        {
            yield return Type(t);
            foreach (var m in t.Methods) yield return Method(m);
            foreach (var f in t.Fields) yield return Field(f);
        }
    }

    static IEnumerable<TypeDefinition> AllTypes(IEnumerable<TypeDefinition> types)
    {
        foreach (var t in types)
        {
            yield return t;
            foreach (var n in AllTypes(t.NestedTypes)) yield return n;
        }
    }
}
