// A stand-in for an old game build's code.
public class GameTracker
{
    public int Score { get; set; }
    public void AddHit(float angle) { }
    public void AddHit(float angle, bool auto) { }
}

public class GameController
{
    public class State { }
    public static int OnlyInV1() => 1;
}

public static class GameGeneric
{
    public static T Make<T>(T x) => x;
}

public class GameBase { public float baseField; }
public class GameItem : GameBase { }

public static class Releases { public const int releaseNumber = 130; }

public static class GameAnon { public static object Make() => new { x = 1, y = 2 }; }
