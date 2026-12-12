using NUnit.Framework;

public class CheckTests
{
    static readonly GameIndex Idx = Index.Build(new[]
    {
        (new BuildInfo("1", "m1", "3.0.0", 1, "public", "2026-01-01"), Fixture.Dir("V1")),
        (new BuildInfo("2", "m2", "3.1.0", 2, "alpha", "2026-02-01"), Fixture.Dir("V2")),
    }, new Dictionary<string, string> { ["public"] = "1", ["alpha"] = "2" });

    static ModUse Use(params string[] members) => new(new HashSet<string>(members), 0);

    [Test]
    public void Check_UsesNewField_FitsOnlyV2()
    {
        var r = Solve.For(Scan.Mod(Fixture.Dll("ModUsesNew"), Idx), Idx, null);
        Assert.That(r.Fits, Is.EqualTo(new[] { new[] { 1, 1 } }));
        Assert.That(r.Recommended, Is.EqualTo("2"));
        Assert.That(r.Checked, Is.EqualTo(3)); // T:GameTracker, AddHit(float), addedLater
        Assert.That(r.Unchecked, Is.EqualTo(0));
    }

    [Test]
    public void Check_HarmonyAttributeTargetCounts() =>
        Assert.That(Scan.Mod(Fixture.Dll("ModHarmonyAttr"), Idx).Members, Does.Contain("M:GameTracker::AddHit(System.Single)"));

    [Test] // Review Focus 3
    public void Check_OnlyUnresolvableReflection_NoRecommendation()
    {
        var r = Solve.For(Scan.Mod(Fixture.Dll("ModReflectOnly"), Idx), Idx, null);
        Assert.That(r.Checked, Is.EqualTo(0));
        Assert.That(r.Unchecked, Is.EqualTo(2));
        Assert.That(r.Recommended, Is.Null);
        Assert.That(r.Fits, Is.Empty);
    }

    [Test]
    public void Check_NothingFits_ListsMissingFromNewest()
    {
        var r = Solve.For(Use("M:GameController::OnlyInV1()", "F:GameTracker::addedLater"), Idx, null);
        Assert.That(r.Fits, Is.Empty);
        Assert.That(r.Recommended, Is.Null);
        Assert.That(r.Missing, Is.EqualTo(new[] { "M:GameController::OnlyInV1()" }));
    }

    [Test] // Iridium, Sapphire: a patch or lookup per game version, each used only where it exists
    public void Check_LookupsNoBuildHasAllOf_JudgedByCompiledCode()
    {
        var lookups = new HashSet<string> { "N:GameController::OnlyInV1", "F:GameTracker::addedLater" };
        var use = new ModUse(lookups.Append("M:GameTracker::AddHit(System.Single)").ToHashSet(), 1) { ByName = lookups };
        var r = Solve.For(use, Idx, null);
        Assert.That(r.Fits, Is.EqualTo(new[] { new[] { 0, 1 } }));
        Assert.That((r.Checked, r.Unchecked), Is.EqualTo((1, 3)));
        // One build has them all: they count.
        use = use with { Members = use.Members.Where(m => !m.EndsWith("addedLater")).ToHashSet() };
        Assert.That(Solve.For(use, Idx, null).Fits, Is.EqualTo(new[] { new[] { 0, 0 } }));
        // Nothing compiled to go by: still fits nothing.
        Assert.That(Solve.For(new ModUse(lookups, 0) { ByName = lookups }, Idx, null).Fits, Is.Empty);
    }

    [Test]
    public void Check_ScanKeepsNameLookupsApart()
    {
        var use = Scan.Mod(Fixture.Dll("ModUsesNew"), Idx); // calls AddHit, looks addedLater up
        Assert.That(use.ByName, Is.EquivalentTo(new[] { "F:GameTracker::addedLater" }));
    }

    [Test]
    public void Check_PrefersPublicOnTie()
    {
        var idx = Index.Build(new[]
        {
            (new BuildInfo("1", "m1", "3.0.0", 1, "public", "2026-01-01"), Fixture.Dir("V1")),
            (new BuildInfo("2", "m2", "3.1.0", 2, "public", "2026-02-01"), Fixture.Dir("V2")),
            (new BuildInfo("3", "m3", "3.1.0", 2, "alpha", "2026-02-02"), Fixture.Dir("V2")),
        });
        Assert.That(Solve.For(Use("M:GameTracker::AddHit(System.Single)"), idx, null).Recommended, Is.EqualTo("2"));
    }

    [Test] // real index: five public 3.4.0 r150 builds; the newest is the one Steam serves
    public void Check_TieAmongPublicBuilds_Newest()
    {
        var idx = Index.Build(new[]
        {
            (new BuildInfo("1", "m1", "3.1.0", 2, "public", "2026-02-01"), Fixture.Dir("V2")),
            (new BuildInfo("2", "m1", "3.1.0", 2, "public", "2026-02-02"), Fixture.Dir("V2")),
            (new BuildInfo("3", "m2", "3.1.0", 2, "alpha", "2026-02-03"), Fixture.Dir("V2")),
        });
        Assert.That(Solve.For(Use("M:GameTracker::AddHit(System.Single)"), idx, null).Recommended, Is.EqualTo("2"));
    }

    [Test]
    public void Check_OverrideWins() =>
        Assert.That(Solve.For(Use("M:GameController::OnlyInV1()"), Idx, "2").Recommended, Is.EqualTo("2"));

    [Test]
    public void Check_NameLookupMatchesAnyOverload()
    {
        Assert.That(Idx.Has("N:GameTracker::AddHit", 0), Is.True);
        Assert.That(Idx.Has("N:GameController::OnlyInV1", 1), Is.False);
    }

    [Test] // a real mod's [HarmonyPatch(..., MethodType.Getter)] crashed the scan: the enum lives in 0Harmony, which mods don't ship
    public void Check_HarmonyEnumFromMissingAssembly_Read()
    {
        var dir = Directory.CreateTempSubdirectory().FullName;
        try
        {
            var dll = Path.Combine(dir, "ModHarmonyEnum.dll");
            File.Copy(Fixture.Dll("ModHarmonyEnum")[0], dll);
            var use = Scan.Mod(new[] { dll }, Idx);
            Assert.That(use.Members, Does.Contain("N:GameTracker::get_Score").And.Contain("N:GameTracker::AddHit"));
            Assert.That(Solve.For(use, Idx, null).Fits, Is.EqualTo(new[] { new[] { 0, 1 } }));
        }
        finally { Directory.Delete(dir, true); }
    }

    [Test] // final review C1: a mod's call to Make<T> reads Make(!!0), the game defines Make(T)
    public void Check_GenericGameMethodCall_Fits()
    {
        var use = Scan.Mod(Fixture.Dll("ModEdges"), Idx);
        Assert.That(use.Members, Does.Contain("N:GameGeneric::Make"));
        Assert.That(Solve.For(use, Idx, null).Fits, Is.EqualTo(new[] { new[] { 0, 1 } }));
    }

    [Test] // final review I1: reflection walks base types; a lookup the index can't place is unchecked, not missing
    public void Check_InheritedLookup_Unchecked()
    {
        var use = Scan.Mod(Fixture.Dll("ModEdges"), Idx);
        Assert.That(use.Members, Has.None.Contains("baseField"));
        Assert.That(use.Unchecked, Is.EqualTo(1));
    }

    [Test] // Course Mod on the real index: its own anonymous type shares a generated name with the game's
    public void Check_ModsOwnTypes_Ignored() =>
        Assert.That(Scan.Mod(Fixture.Dll("ModEdges"), Idx).Members, Has.None.Contains("AnonymousType"));

    [Test]
    public void Check_FieldRefsAndConstructors_Checked()
    {
        var use = Scan.Mod(Fixture.Dll("ModLookups"), Idx);
        Assert.That(use.Members, Does.Contain("F:GameTracker::addedLater").And.Contain("N:GameController::.ctor"));
    }

    [Test] // FieldRefAccess to a field no build has, Traverse's two steps, and Other's run-time name
    public void Check_LookupsItCantPlace_Unchecked() =>
        Assert.That(Scan.Mod(Fixture.Dll("ModLookups"), Idx).Unchecked, Is.EqualTo(4));

    [Test]
    public void Check_AnotherCallsArguments_NotTheLookups() =>
        Assert.That(Scan.Mod(Fixture.Dll("ModLookups"), Idx).Members, Does.Not.Contain("N:GameController::OnlyInV1"));

    [Test] // a damaged DLL is one thing it couldn't check, not a reason to give up on the mod
    public void Check_DamagedDll_OthersStillRead([Values(0.3, 0.6)] double keep)
    {
        var dir = Directory.CreateTempSubdirectory().FullName;
        try
        {
            var bytes = File.ReadAllBytes(Fixture.Dll("ModUsesNew")[0]);
            File.WriteAllBytes(Path.Combine(dir, "Damaged.dll"), bytes[..(int)(bytes.Length * keep)]);
            File.Copy(Fixture.Dll("ModHarmonyAttr")[0], Path.Combine(dir, "Good.dll"));
            var use = Scan.Mod(Directory.GetFiles(dir), Idx);
            Assert.That(use.Members, Does.Contain("M:GameTracker::AddHit(System.Single)"));
            Assert.That(use.Unchecked, Is.EqualTo(1));
        }
        finally { Directory.Delete(dir, true); }
    }

    [Test] // cut after the last of its code: still read in full
    public void Check_DllMissingOnlyItsTail_Read()
    {
        var dir = Directory.CreateTempSubdirectory().FullName;
        try
        {
            var bytes = File.ReadAllBytes(Fixture.Dll("ModUsesNew")[0]);
            File.WriteAllBytes(Path.Combine(dir, "Tail.dll"), bytes[..(int)(bytes.Length * 0.9)]);
            var use = Scan.Mod(Directory.GetFiles(dir), Idx);
            Assert.That(use.Members, Is.EquivalentTo(Scan.Mod(Fixture.Dll("ModUsesNew"), Idx).Members));
        }
        finally { Directory.Delete(dir, true); }
    }

    [Test] // a native library holds no game uses, so skipping it leaves nothing unchecked
    public void Check_NativeDll_NotCounted()
    {
        var dir = Directory.CreateTempSubdirectory().FullName;
        try
        {
            var bytes = File.ReadAllBytes(Fixture.Dll("ModUsesNew")[0]);
            int header;
            using (var pe = new System.Reflection.PortableExecutable.PEReader(new MemoryStream(bytes))) header = pe.PEHeaders.PEHeaderStartOffset;
            bytes.AsSpan(header + 208, 8).Clear(); // PE32's .NET header entry: without it, Windows sees a native DLL
            File.WriteAllBytes(Path.Combine(dir, "Native.dll"), bytes);
            File.Copy(Fixture.Dll("ModHarmonyAttr")[0], Path.Combine(dir, "Good.dll"));
            Assert.That(Scan.Mod(Directory.GetFiles(dir), Idx).Unchecked, Is.EqualTo(0));
        }
        finally { Directory.Delete(dir, true); }
    }

    // JipperResourcePack ships VersionSafe.R136 to R149 and loads the highest one not above the game's release,
    // or the lowest on an older game. The fixture builds are releases 1 and 2.
    static CompatResult PerRelease(string r1, string r2)
    {
        var dir = Directory.CreateTempSubdirectory().FullName;
        try
        {
            File.Copy(Fixture.Dll("ModHarmonyAttr")[0], Path.Combine(dir, "Mod.dll"));
            File.Copy(Fixture.Dll("ModReflectOnly")[0], Path.Combine(dir, $"Mod.Safe.{r1}.dll"));
            File.Copy(Fixture.Dll("ModUsesNew")[0], Path.Combine(dir, $"Mod.Safe.{r2}.dll"));
            return Solve.For(Scan.Mod(Directory.GetFiles(dir), Idx), Idx, null);
        }
        finally { Directory.Delete(dir, true); }
    }

    [Test]
    public void Check_DllPerRelease_EachBuildUsesItsOwn()
    {
        var r = PerRelease("R1", "R2");
        Assert.That(r.Fits, Is.EqualTo(new[] { new[] { 0, 1 } }));
        Assert.That(r.Recommended, Is.EqualTo("2"));
        Assert.That(r.Unchecked, Is.EqualTo(0), "counted for the recommended build, whose DLL has no reflection");
    }

    [Test]
    public void Check_DllPerRelease_OlderGameUsesLowest() =>
        Assert.That(PerRelease("R7", "R2").Fits, Is.EqualTo(new[] { new[] { 1, 1 } }));
}
