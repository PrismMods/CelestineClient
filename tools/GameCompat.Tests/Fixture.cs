using Mono.Cecil;

/// <summary>Paths to the fixture "game builds" the test project builds alongside itself.</summary>
static class Fixture
{
    static readonly string ToolsDir = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "../../../.."));

    /// <summary>The managed dir of fixture build <paramref name="name"/> (V1, V2), holding its Assembly-CSharp.dll.</summary>
    public static string Dir(string name) =>
        Directory.GetFiles(Path.Combine(ToolsDir, "GameCompat.Tests/Fixtures", name, "bin"), "Assembly-CSharp.dll", SearchOption.AllDirectories)
            .Select(Path.GetDirectoryName).First()!;

    /// <summary>The built DLL of fixture mod <paramref name="name"/>.</summary>
    public static string[] Dll(string name) =>
        new[] { Directory.GetFiles(Path.Combine(ToolsDir, "GameCompat.Tests/Fixtures", name, "bin"), name + ".dll", SearchOption.AllDirectories).First() };

    public static AssemblyDefinition Asm(string name) => AssemblyDefinition.ReadAssembly(Path.Combine(Dir(name), "Assembly-CSharp.dll"));
}
